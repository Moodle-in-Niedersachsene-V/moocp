#!/usr/bin/env python3
"""Sammelt eigene Agenten-Chats mit moocp-Aufrufen in einen privaten Ordner.

    python sammeln.py <zielordner> [--rechner <kürzel>] [--namen <datei>]

Liest nur die Chatverläufe von Claude Code, Codex und Antigravity unter dem
Benutzerordner. Schreibt `roh/` (JSONL, Zugangsdaten maskiert, Bilddaten
entfernt), `lesbar/` (Markdown) und `index.csv`. Werkzeuge werden am Namen
erkannt, der Name des MCP-Servers ist egal. Chats mit Hinweisen auf einzelne
Lernende landen getrennt in `mit-lernendendaten/` und werden nicht
ausgewertet. Der Zielordner muss außerhalb jedes Git-Checkouts liegen; sein
Inhalt ist vertraulich.
"""
import argparse
from collections import Counter
import csv
from functools import partial
import glob
import hashlib
import json
from multiprocessing import Pool
import os
from pathlib import Path
import re
import sys

from gemeinsam import GOLDEN, load_tools, outside_checkout

# Signs of a correction by the user and of a failed call.
CORRECTION = re.compile(
    r"\b(nein\b|falsch|stimmt nicht|nicht richtig|hast du vergessen|du hast .{0,40}(vergessen|übersehen)"
    r"|das (war|ist) nicht|ich wollte|ich hatte .{0,30}gesagt|schon wieder|immer noch nicht"
    r"|funktioniert nicht|geht nicht|klappt nicht|warum hast du|solltest du|rückgängig|fehlt (noch|immer))",
    re.I)
FAILURE = re.compile(
    r"^(Fehler|Error|Abgebrochen|Abgelehnt|Nicht ausgeführt|MCP error|Encountered error)"
    r"|verified\W{1,4}false|InputValidationError|weicht ab", re.I | re.M)
# Privacy filter: a chat that may concern single learners is set aside.
LEARNERS = re.compile(
    r"abgaben? .{0,40}(bewert|korrigier|benot)"
    r"|\b(bewertung|note|punkte|rückmeldung|feedback) (für|von|zu) [A-ZÄÖÜ][a-zäöü]{2,}\b"
    r"|förderbedarf|nachteilsausgleich|\bhat .{0,30}(abgegeben|eingereicht)"
    r"|notenliste|klassenliste|schülerliste", re.I)
SECRETS = [
    re.compile(r"(?<![A-Za-z0-9])(gh[pousr]_|github_pat_|glpat-|sk-(?:ant-|proj-)?|xox[abpr]-|AKIA)"
               r"[A-Za-z0-9_\-]{12,}"),
    re.compile(r"eyJ[A-Za-z0-9_\-]{15,}\.[A-Za-z0-9_\-]{15,}\.[A-Za-z0-9_\-]{10,}"),
    re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----.*?-----END [A-Z ]*PRIVATE KEY-----", re.S),
]
SECRET_VALUE = re.compile(
    r"""((?:[A-Z0-9]+_)*(?:PASSWORD|PASSWORT|PASSWD|SECRET|API_KEY|TOKEN)\s*=\s*\\*["']?)"""
    r"""([^\s"'\\$<>{}()*,;]{6,})""")
SECRET_URL = re.compile(r"(https?://[^\s/:@\"']+:)([^\s/@\"']{4,})(@)")
REMOVED = "[ZUGANGSDATEN ENTFERNT]"
IMAGE = "[BILDDATEN ENTFERNT]"
# Messages the tools write in the user's name.
AUTOMATIC = ("Delegated task", "<task-notification", "Caveat:", "<command-", "<local-command",
             "[Request interrupted", "Context handoff", "Thread ", "Base directory for this skill",
             "This session is being continued")
SOURCES = [
    ("claude", ".claude*/projects/**/*.jsonl"),
    ("codex", ".codex*/sessions/**/*.jsonl"),
    ("codex", ".codex*/archived_sessions/**/*.jsonl"),
    ("antigravity", ".t3/userdata/providers/antigravity/*/antigravity-acp/brain/*/"
                    ".system_generated/logs/transcript_full.jsonl"),
    ("antigravity", ".gemini/**/brain/*/.system_generated/logs/transcript_full.jsonl"),
]


def mask(text, found):
    for pattern in SECRETS:
        text, count = pattern.subn(REMOVED, text)
        found["secrets"] += count
    text, count = SECRET_VALUE.subn(r"\1" + REMOVED, text)
    found["secrets"] += count
    text, count = SECRET_URL.subn(r"\1" + REMOVED + r"\3", text)
    found["secrets"] += count
    return text


def clean(value, found):
    """Masks secrets and replaces image data."""
    if isinstance(value, dict):
        return {k: clean(v, found) for k, v in value.items() if k != "encrypted_content"}
    if isinstance(value, list):
        return [clean(v, found) for v in value]
    if isinstance(value, str):
        if len(value) > 2000 and (value.startswith("data:image")
                                  or re.fullmatch(r"[A-Za-z0-9+/=\s]+", value[:2000])):
            found["images"] += 1
            return IMAGE
        value, count = re.subn(r"data:image/[a-z+]+;base64,[A-Za-z0-9+/=]{500,}", IMAGE, value)
        found["images"] += count
        return mask(value, found)
    return value


def text_of(content):
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return "\n".join(text_of(x) for x in content)
    if isinstance(content, dict):
        return text_of(content.get("text") or content.get("content")
                       or ("[Bild]" if "image" in str(content.get("type")) else ""))
    return "" if content is None else str(content)


def records(file):
    with open(file, encoding="utf-8", errors="replace") as lines:
        for line in lines:
            try:
                record = json.loads(line)
            except ValueError:
                continue
            if isinstance(record, dict):
                yield record


class Filter:
    """Which MCP calls count as moocp."""

    def __init__(self, tools, servers, other_servers):
        self.tools, self.servers, self.other_servers = tools, servers, other_servers

    def __call__(self, server, tool):
        if server in self.servers:
            return True
        return (tool in self.tools and tool != "status"
                and not any(other in (server or "") for other in self.other_servers))


# Each reader returns events, dict(art=nutzer|ki|moocp|werkzeug, zeit, ...), and metadata.

def read_claude(file, is_moocp):
    events, pending, meta = [], {}, {}
    for record in records(file):
        if record.get("type") not in ("user", "assistant"):
            continue
        message = record.get("message") or {}
        time, content = record.get("timestamp"), message.get("content")
        meta.setdefault("cwd", record.get("cwd"))
        if message.get("model") and message["model"] != "<synthetic>":
            meta.setdefault("models", Counter())[message["model"]] += 1
        for block in [{"type": "text", "text": content}] if isinstance(content, str) else content or []:
            kind = block.get("type")
            if kind == "text":
                role = "ki" if record["type"] == "assistant" else "system" if record.get("isMeta") else "nutzer"
                events.append(dict(art=role, zeit=time, text=block["text"]))
            elif kind == "tool_use":
                name = block.get("name", "")
                mcp = re.match(r"mcp__(.+?)__(.+)", name)
                event = dict(art="werkzeug", zeit=time, name=name, args=block.get("input"), erg="",
                             fehler=False)
                if mcp and is_moocp(*mcp.groups()):
                    event.update(art="moocp", server=mcp[1], name=mcp[2])
                elif name == "Skill":
                    event["skill"] = (block.get("input") or {}).get("skill")
                pending[block.get("id")] = event
                events.append(event)
            elif kind == "tool_result" and block.get("tool_use_id") in pending:
                event = pending[block["tool_use_id"]]
                event["erg"] = text_of(block.get("content"))
                event["fehler"] = bool(block.get("is_error"))
    return events, meta


def read_codex(file, is_moocp):
    events, meta = [], {}
    for record in records(file):
        payload, time = record.get("payload") or {}, record.get("timestamp")
        if record.get("type") == "session_meta":
            meta["cwd"] = payload.get("cwd")
        if record.get("type") == "turn_context" and payload.get("model"):
            meta.setdefault("models", Counter())[payload["model"]] += 1
        item = payload.get("item") if payload.get("type") == "item_completed" else None
        if not isinstance(item, dict):
            continue
        kind = item.get("type")
        if kind == "UserMessage":
            events.append(dict(art="nutzer", zeit=time, text=text_of(item.get("content"))))
        elif kind == "AgentMessage":
            events.append(dict(art="ki", zeit=time, text=text_of(item.get("content"))))
        elif kind == "McpToolCall":
            result = item.get("result") or {}
            events.append(dict(
                art="moocp" if is_moocp(item.get("server"), item.get("tool")) else "werkzeug",
                zeit=time, server=item.get("server"), name=item.get("tool"), args=item.get("arguments"),
                erg=text_of(result.get("content")) or text_of(item.get("error")),
                fehler=bool(result.get("isError") or item.get("error") or item.get("status") == "failed")))
        elif kind == "CommandExecution":
            events.append(dict(
                art="werkzeug", zeit=time, name="shell",
                args=" ".join(map(str, item.get("command") or []))[:4000],
                erg=text_of(item.get("aggregated_output") or item.get("output"))[:4000],
                fehler=item.get("status") == "failed"))
    return events, meta


def read_antigravity(file, is_moocp):
    events, meta, waiting, folders = [], {}, [], Counter()
    for record in records(file):
        kind, time, content = record.get("type"), record.get("created_at"), record.get("content") or ""
        if record.get("model"):
            meta.setdefault("models", Counter())[record["model"]] += 1
        if kind == "USER_INPUT":
            events.append(dict(art="nutzer", zeit=time, text=content))
        elif kind == "PLANNER_RESPONSE":
            if content:
                events.append(dict(art="ki", zeit=time, text=content))
            waiting = []
            for call in record.get("tool_calls") or []:
                args, name = call.get("args") or {}, call.get("name")
                # No working folder is recorded; the most frequent path stands in.
                for path in re.findall(r"/(?:home|Users)/[^\s\"']+", json.dumps(args, ensure_ascii=False)):
                    if "/providers/" not in path:
                        folders["/".join(path.split("/")[:7])] += 1
                event = dict(art="werkzeug", zeit=time, name=name, args=args, erg="", fehler=False)
                if name == "call_mcp_tool" and is_moocp(args.get("ServerName"), args.get("ToolName")):
                    event.update(art="moocp", server=args.get("ServerName"), name=args.get("ToolName"),
                                 args=args.get("Arguments"))
                waiting.append(event)
                events.append(event)
        elif kind in ("GENERIC", "ERROR_MESSAGE") and waiting:
            event = waiting.pop(0)
            event["erg"] = content
            event["fehler"] = record.get("status") == "ERROR"
    meta["cwd"] = folders.most_common(1)[0][0] if folders else ""
    return events, meta


READERS = {"claude": read_claude, "codex": read_codex, "antigravity": read_antigravity}


def user_text(text):
    text = re.sub(r"<(t3_code_instructions|system-reminder|ADDITIONAL_METADATA|environment_context)>.*?</\1>",
                  "", text, flags=re.S)
    text = re.sub(r"</?USER_REQUEST>", "", text).strip()
    return "" if text.startswith(AUTOMATIC) else text


def skills_of(events):
    found = {e["skill"] for e in events if e.get("skill")}
    for event in events:
        if event["art"] == "werkzeug":
            found |= set(re.findall(r"skills/([\w-]+)/SKILL\.md",
                                    json.dumps(event.get("args"), ensure_ascii=False)))
    return sorted(found)


def collect(options, job):
    """Writes one chat; returns its index row, or None if it does not use moocp."""
    source, file = job
    is_moocp = options["filter"]
    with open(file, encoding="utf-8", errors="replace") as handle:
        raw = handle.read()
    # Codex writes the chats of its automatic approval reviewer too.
    if source == "codex" and "The following is the Codex agent history" in raw[:200000]:
        return None
    if "mcp_aufruf.sh" not in raw and not any(tool in raw for tool in is_moocp.tools - {"status"}):
        return None
    try:
        events, meta = READERS[source](file, is_moocp)
    except Exception as error:  # a foreign format must not stop the whole run
        print("FEHLER", file, error, file=sys.stderr)
        return None
    calls = [e for e in events if e["art"] == "moocp"]
    script = [e for e in events if e["art"] == "werkzeug" and re.search(
        r"mcp_aufruf\.sh\s+\\*[\"']?[a-z_]+\s", json.dumps(e.get("args"), ensure_ascii=False))]
    if not calls and not script:
        return None

    names = set(options["names"].findall(raw)) if options["names"] else set()
    learner_hints = sum(len(LEARNERS.findall(user_text(e["text"]) if e["art"] == "nutzer" else e["text"]))
                        for e in events if e["art"] in ("nutzer", "ki"))
    private = len(names) >= 3 or learner_hints >= 3
    target = Path(options["target"], "mit-lernendendaten" if private else "")
    found = Counter()
    when = next((e["zeit"] for e in events if e.get("zeit")), "") or ""
    chat = f"{when[:10]}-{options['machine']}-{source}-{hashlib.sha1(file.encode()).hexdigest()[:8]}"
    with open(target / "roh" / f"{chat}.jsonl", "w", encoding="utf-8", newline="\n") as out:
        for record in records(file):
            out.write(json.dumps(clean(record, found), ensure_ascii=False) + "\n")

    failed = [e for e in calls if e["fehler"] or FAILURE.search((e["erg"] or "")[:600])]
    same = Counter((e["name"], json.dumps(e["args"], sort_keys=True, ensure_ascii=False)) for e in calls)
    messages = [t for t in (user_text(e["text"]) for e in events if e["art"] == "nutzer") if t]
    corrections = [t for t in messages[1:] if CORRECTION.search(t[:1500])]
    folder = meta.get("cwd") or ""
    development = options["development"]
    category = "entwicklung" if development and development.search(folder) else "kursarbeit"

    ignored = Counter()  # the raw copy above already counted these
    with open(target / "lesbar" / f"{chat}.md", "w", encoding="utf-8", newline="\n") as out:
        out.write(f"# {chat}\n\nOrdner: {folder}  \nKategorie: {category}  \n"
                  f"Modelle: {dict(meta.get('models', {}))}  \nmoocp-Aufrufe: {len(calls)}, "
                  f"mit Fehlerhinweis: {len(failed)}, Korrekturen: {len(corrections)}\n")
        first = True
        for event in events:
            if event["art"] == "nutzer":
                text = user_text(event["text"])
                if not text:
                    continue
                mark = " ⟵ KORREKTUR?" if not first and CORRECTION.search(text[:1500]) else ""
                first = False
                out.write(f"\n## Nutzer{mark} ({event['zeit']})\n\n{mask(text[:20000], ignored)}\n")
            elif event["art"] == "ki":
                out.write(f"\n### KI\n\n{mask(event['text'], ignored)}\n")
            elif event["art"] == "moocp":
                mark = " ⟵ FEHLER?" if event in failed else ""
                args = json.dumps(clean(event["args"], ignored), ensure_ascii=False)
                result = clean(event["erg"] or "", ignored)
                cut = " […gekürzt, siehe roh/]" if len(result) > 3000 else ""
                out.write(f"\n**moocp `{event['server']}.{event['name']}`**{mark}\n\n```\n{args[:3000]}\n"
                          f"→ {result[:3000]}{cut}\n```\n")
            elif event["art"] == "werkzeug":
                args = mask(json.dumps(event.get("args"), ensure_ascii=False), ignored)[:300]
                mark = " ⟵ fehlgeschlagen" if event["fehler"] else ""
                out.write(f"\n- `{event['name']}` {args}{mark}\n")

    def tally(entries):
        return " ".join(f"{k}:{v}" for k, v in Counter(e["name"] for e in entries).most_common())

    return dict(
        id=chat, rechner=options["machine"], quelle=source, kategorie=category, datum=when[:10],
        modelle=" ".join(meta.get("models", {})), ordner=folder, aufrufe=len(calls),
        skriptaufrufe=len(script), fehlerhinweise=len(failed),
        wiederholungen=sum(n - 1 for n in same.values() if n > 2), nutzernachrichten=len(messages),
        korrekturen=len(corrections), werkzeuge=tally(calls), fehlerwerkzeuge=tally(failed),
        skills=" ".join(skills_of(events)), lernendendaten="ja" if private else "nein",
        lernende_hinweise=learner_hints, lernende_namen=len(names),
        auffaellig="ja" if failed or corrections or len(same) < len(calls) - 1 else "nein",
        zugangsdaten_maskiert=found["secrets"], bilder_entfernt=found["images"],
        erste_nachricht=mask(re.sub(r"\s+", " ", messages[0])[:200], ignored) if messages else "")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("zielordner", help="privater Ordner außerhalb jedes Git-Checkouts")
    parser.add_argument("--rechner", default="rechner", help="Kürzel für die Dateinamen")
    parser.add_argument("--werkzeugliste", default=GOLDEN, help="Werkzeuge, an denen Aufrufe erkannt werden")
    parser.add_argument("--zusatzliste", help="weitere Werkzeuge (JSON), etwa aus Plugins")
    parser.add_argument("--server", action="append", default=["moocp"],
                        help="MCP-Servername, dessen Aufrufe immer zählen (mehrfach)")
    parser.add_argument("--ohne-server", action="append", default=[],
                        help="fremder MCP-Server mit gleichen Werkzeugnamen (Namensteil, mehrfach)")
    parser.add_argument("--entwicklung", help="Muster für Arbeitsordner, die als Entwicklung zählen")
    parser.add_argument("--namen", help="Datei mit Namen von Lernenden (einer je Wort), privat halten")
    parser.add_argument("--heim", default=Path.home(), help="Ordner, unter dem die Chatverläufe liegen")
    args = parser.parse_args()

    target = outside_checkout(args.zielordner, "Der Zielordner")
    tools = {t["name"] for t in load_tools(args.werkzeugliste)}
    if args.zusatzliste:
        tools |= {t["name"] for t in load_tools(args.zusatzliste)}
    names = None
    if args.namen:
        words = outside_checkout(args.namen, "Die Namensdatei").read_text(encoding="utf-8").split()
        if words:
            names = re.compile(r"\b(?:" + "|".join(map(re.escape, words)) + r")\b")
    options = {"target": str(target), "machine": args.rechner, "names": names,
               "filter": Filter(tools, set(args.server), args.ohne_server),
               "development": re.compile(args.entwicklung, re.I) if args.entwicklung else None}
    for part in ("", "mit-lernendendaten"):
        for kind in ("roh", "lesbar"):
            (target / part / kind).mkdir(parents=True, exist_ok=True)

    jobs, seen = [], set()
    for source, pattern in SOURCES:
        found = glob.glob(os.path.join(glob.escape(str(args.heim)), pattern), recursive=True)
        for file in sorted(found):
            real = os.path.realpath(file)
            if real not in seen:
                seen.add(real)
                jobs.append((source, file))
    with Pool(4) as pool:
        rows = [r for r in pool.imap_unordered(partial(collect, options), jobs, chunksize=4) if r]
    rows.sort(key=lambda r: r["id"])
    for key, count in Counter((r["quelle"], r["kategorie"], "Lernendendaten: " + r["lernendendaten"])
                              for r in rows).items():
        print(count, *key)
    totals = (f"{k}: {sum(int(r[k]) for r in rows)}"
              for k in ("aufrufe", "fehlerhinweise", "korrekturen", "zugangsdaten_maskiert"))
    print("Dateien geprüft:", len(jobs), "Chats:", len(rows), *totals)
    with open(target / "index.csv", "w", newline="", encoding="utf-8") as out:
        writer = csv.DictWriter(out, list(rows[0]) if rows else ["id"])
        writer.writeheader()
        writer.writerows(rows)


if __name__ == "__main__":
    main()
