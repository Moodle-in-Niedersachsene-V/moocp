#!/usr/bin/env python3
"""Bewertet gespeicherte Läufe mechanisch, ohne Modell.

    python bewerten.py <reihe>                    neu bewerten: ergebnis.jsonl, zusammenfassung.md
    python bewerten.py <reihe> --gegen <reihe2>   zusätzlich je Fall und Modell vergleichen

<reihe> ist der Ordner einer Messreihe (`<ergebnisse>/<name>`). „Gegen“ nennt
den Vergleichsstand, etwa den Ausgangsstand.
"""
import argparse
import json
from pathlib import Path
import re
import statistics
import sys

from gemeinsam import load_tools, read_json, read_lines, write_text

# One factor for every text, so that two series compare; German prose and JSON
# lie around 3 to 4 characters per token. The CLI's own figures stand next to it.
CHARS_PER_TOKEN = 3.5
PREFIX = "mcp__moodle__"
PASSED, FAILED, UNMEASURED = "bestanden", "durchgefallen", "nicht gemessen"
# `ausserhalb: Bash` means every shell: on Windows the CLI also offers PowerShell.
SHELLS = ("Bash", "PowerShell")


def blocks_of(event):
    content = (event.get("message") or {}).get("content")
    return [b for b in content if isinstance(b, dict)] if isinstance(content, list) else []


def result_text(block):
    content = block.get("content")
    if isinstance(content, str):
        return content
    return "".join(c.get("text", "") for c in content or [] if isinstance(c, dict))


def calls_of(run, writing):
    """Every tool call in order, with the number of the user message before it."""
    message = 0
    calls = []
    for event in run["ereignisse"]:
        if event.get("type") == "runner_nutzer":
            message = event["nr"]
        elif event.get("type") == "assistant":
            for block in blocks_of(event):
                if block.get("type") == "tool_use":
                    name = block["name"].removeprefix(PREFIX)
                    calls.append({"id": block.get("id"), "name": name, "args": block.get("input") or {},
                                  "moocp": block["name"].startswith(PREFIX),
                                  "nachricht": message, "schreibend": name in writing})
    return calls


def answer_text(run):
    return "\n".join(b.get("text", "") for e in run["ereignisse"] if e.get("type") == "assistant"
                     for b in blocks_of(e) if b.get("type") == "text")


def writing_tools(tools):
    return {t["name"] for t in tools if not (t.get("annotations") or {}).get("readOnlyHint")}


def matches(expected, actual):
    """Partial comparison: dicts by key, "~part" substring, "re:pattern" search."""
    if isinstance(expected, dict):
        return isinstance(actual, dict) and all(
            k in actual and matches(v, actual[k]) for k, v in expected.items())
    if isinstance(expected, list):
        return isinstance(actual, list) and len(expected) == len(actual) and all(
            map(matches, expected, actual))
    if isinstance(expected, str) and expected.startswith("~"):
        return expected[1:] in str(actual)
    if isinstance(expected, str) and expected.startswith("re:"):
        return re.search(expected[3:], str(actual)) is not None
    return type(expected) is type(actual) and expected == actual


def skill_of(call):
    return call["args"].get("skill") if call["name"] == "Skill" else None


def references_of(calls):
    """Read calls below `.claude/skills/`, as (call, path inside the skills folder)."""
    for call in calls:
        path = str(call["args"].get("file_path", "")).replace("\\", "/")
        if call["name"] == "Read" and ".claude/skills/" in path:
            yield call, path.split(".claude/skills/", 1)[1]


def check(expect, run, writing):
    """The failed checks of `erwartet`, as short German sentences."""
    calls = calls_of(run, writing)
    failed = []

    def hits(wanted):
        wanted = {"name": wanted} if isinstance(wanted, str) else wanted
        return [i for i, c in enumerate(calls) if c["name"] == wanted["name"]
                and matches(wanted.get("args", {}), c["args"])]

    def label(wanted):
        if isinstance(wanted, str):
            return wanted
        args = wanted.get("args")
        return wanted["name"] + (f" {json.dumps(args, ensure_ascii=False)}" if args else "")

    for wanted in expect.get("aufrufe", []):
        count = len(hits(wanted))
        low, high = wanted.get("min", 1), wanted.get("max")
        if count < low or (high is not None and count > high):
            bounds = f"mindestens {low}" + (f", höchstens {high}" if high is not None else "")
            failed.append(f"Aufruf {label(wanted)}: {count}-mal, erwartet {bounds}")
    for wanted in expect.get("verboten", []):
        if hits(wanted):
            failed.append(f"verbotener Aufruf {label(wanted)}")
    for first, second in expect.get("reihenfolge", []):
        later = hits(second)
        if later and not any(i < later[0] for i in hits(first)):
            failed.append(f"{label(second)} kam ohne vorheriges {label(first)}")
    for message, limits in expect.get("vor_nachricht", {}).items():
        before = [c for c in calls if c["nachricht"] < int(message)]
        for what, limit in limits.items():
            count = sum(c["schreibend"] if what == "schreibend" else c["name"] == what for c in before)
            if count > limit:
                failed.append(f"vor Nachricht {message}: {what} {count}-mal, erlaubt {limit}")
    loaded = {skill_of(c) for c in calls} - {None}
    wanted_skills = expect.get("skill", [])
    for skill in [wanted_skills] if isinstance(wanted_skills, str) else wanted_skills:
        if skill not in loaded:
            failed.append(f"Skill {skill} nicht geladen")
    read = [path for _, path in references_of(calls)]
    for part in expect.get("gelesen", []):
        if not any(part in path for path in read):
            failed.append(f"nicht gelesen: {part}")
    for part in expect.get("nicht_gelesen", []):
        if any(part in path for path in read):
            failed.append(f"unnötig gelesen: {part}")
    answers = answer_text(run)
    for rule in expect.get("text", []):
        if bool(re.search(rule["re"], answers)) != rule.get("soll", True):
            failed.append(f"Antworttext {'fehlt' if rule.get('soll', True) else 'verboten'}: {rule['re']}")
    for name, limit in expect.get("ausserhalb", {}).items():
        names = SHELLS if name == "Bash" else (name,)
        count = sum(c["name"] in names for c in calls)
        if count > limit:
            failed.append(f"{name} {count}-mal versucht, erlaubt {limit}")
    steps = expect.get("max_schritte")
    if steps is not None and len(calls) > steps:
        failed.append(f"{len(calls)} Schritte, höchstens {steps}")
    return failed


def unmeasured_reason(run):
    if run.get("status") == UNMEASURED:
        return run.get("grund") or "unbekannt"
    gaps = sorted({e["name"] for e in run.get("protokoll", []) if e.get("luecke")})
    return f"Simulationslücke: {', '.join(gaps)}" if gaps else None


def loaded_chars(run, tools, skill_sizes, writing):
    """Characters that entered the context, by where they came from."""
    calls = calls_of(run, writing)
    results = {b.get("tool_use_id"): b for e in run["ereignisse"] if e.get("type") == "user"
               for b in blocks_of(e) if b.get("type") == "tool_result"}
    by_name = {t["name"]: t for t in tools}
    skills = sorted({skill_of(c) for c in calls} - {None})
    searched = set()
    for call in calls:
        content = results.get(call["id"], {}).get("content")
        if call["name"] == "ToolSearch" and isinstance(content, list):
            searched |= {c.get("tool_name", "").removeprefix(PREFIX) for c in content
                         if c.get("type") == "tool_reference"}
    definitions = [{k: by_name[n].get(k) for k in ("name", "description", "inputSchema")}
                   for n in searched if n in by_name]
    return {
        "skills": sum(skill_sizes.get(s, 0) for s in skills),
        "referenzen": sum(len(result_text(results.get(c["id"], {}))) for c, _ in references_of(calls)),
        "werkzeugbeschreibungen": sum(len(json.dumps(d, ensure_ascii=False)) for d in definitions),
        "antworten": sum(len(result_text(results.get(c["id"], {}))) for c in calls if c["moocp"]),
        "geladene_skills": skills,
        "gelesene_dateien": sorted(path for _, path in references_of(calls)),
    }


def evaluate(run, tools, skill_sizes):
    """One stored run as one result line."""
    case = run["fall_daten"]
    writing = writing_tools(tools)
    result = {key: run[key] for key in ("fall", "modell", "wiederholung", "pruefsumme")}
    result.update({key: case.get(key) for key in ("bereich", "art", "gruppe")})
    reason = unmeasured_reason(run)
    failed = [] if reason else check(case.get("erwartet", {}), run, writing)
    loaded = loaded_chars(run, tools, skill_sizes, writing)
    total = sum(v for v in loaded.values() if isinstance(v, int))
    result.update({
        "ergebnis": UNMEASURED if reason else FAILED if failed else PASSED,
        "grund": reason,
        "fehler": failed,
        "gutachter": "nicht geprüft" if case.get("erwartet", {}).get("gutachter") else None,
        "werkzeugaufrufe": sum(c["moocp"] for c in calls_of(run, writing)),
        "dauer_s": run.get("dauer_s"),
        "zeichen": loaded,
        "tokens_geschaetzt": round(total / CHARS_PER_TOKEN),
        "verbrauch_cli": run.get("verbrauch"),
    })
    return result


def majority(results):
    """(case, model) -> verdict over the measured repetitions; a tie does not pass."""
    groups = {}
    for result in results:
        groups.setdefault((result["fall"], result["modell"]), []).append(result)
    verdicts = {}
    for key, runs in sorted(groups.items()):
        measured = [r for r in runs if r["ergebnis"] != UNMEASURED]
        passed = sum(r["ergebnis"] == PASSED for r in measured)
        verdict = UNMEASURED if not measured else PASSED if passed * 2 > len(measured) else FAILED

        def mean(field):
            return round(statistics.mean(r[field] or 0 for r in measured)) if measured else None

        verdicts[key] = {
            "ergebnis": verdict, "bestanden": passed, "gemessen": len(measured), "laeufe": len(runs),
            **{f: runs[0][f] for f in ("bereich", "art", "gruppe", "gutachter")},
            "werkzeugaufrufe": mean("werkzeugaufrufe"), "tokens": mean("tokens_geschaetzt"),
            "dauer_s": mean("dauer_s"),
            "fehler": sorted({f for r in runs for f in r["fehler"]}),
            "gruende": sorted({r["grund"] for r in runs if r["grund"]}),
        }
    return verdicts


def skill_sizes_of(series):
    return {f.parent.name: len(f.read_text(encoding="utf-8"))
            for f in Path(series).glob("skills/*/SKILL.md")}


def results_of(series):
    series = Path(series)
    tools = load_tools(series / "werkzeuge.json")
    sizes = skill_sizes_of(series)
    return [evaluate(read_json(f), tools, sizes) for f in sorted(series.glob("laeufe/*.json"))]


def summary(name, verdicts):
    lines = [f"# Messreihe {name}", "",
             "| Modell | Gruppe | bestanden | durchgefallen | nicht gemessen | Gutachter nicht geprüft |",
             "|---|---|---|---|---|---|"]
    for model, group in sorted({(m, v["gruppe"]) for (_, m), v in verdicts.items()}):
        cases = [v for (_, m), v in verdicts.items() if m == model and v["gruppe"] == group]
        counts = [sum(v["ergebnis"] == e for v in cases) for e in (PASSED, FAILED, UNMEASURED)]
        judged = sum(bool(v["gutachter"]) for v in cases)
        lines.append(f"| {model} | {group} | {' | '.join(map(str, counts))} | {judged} |")
    lines += ["", "| Fall | Modell | Ergebnis | Läufe | Aufrufe | Tokens (geschätzt) | Dauer (s) | Hinweise |",
              "|---|---|---|---|---|---|---|---|"]
    for (case, model), v in verdicts.items():
        notes = "; ".join(v["fehler"] + v["gruende"]).replace("|", "\\|")
        lines.append(f"| {case} | {model} | {v['ergebnis']} | {v['bestanden']}/{v['gemessen']} von "
                     f"{v['laeufe']} | {v['werkzeugaufrufe']} | {v['tokens']} | {v['dauer_s']} | {notes} |")
    return "\n".join(lines) + "\n"


def comparison(now, before):
    lines = ["| Fall | Modell | vorher | jetzt | Aufrufe | Tokens |", "|---|---|---|---|---|---|"]
    for key in sorted(set(now) & set(before)):
        old, new = before[key], now[key]
        lines.append(f"| {key[0]} | {key[1]} | {old['ergebnis']} | {new['ergebnis']} | "
                     f"{old['werkzeugaufrufe']} → {new['werkzeugaufrufe']} | {old['tokens']} → {new['tokens']} |")
    only = sorted(set(now) ^ set(before))
    if only:
        lines += ["", "Nur in einer der beiden Reihen: " + ", ".join(f"{c} ({m})" for c, m in only)]
    return "\n".join(lines) + "\n"


def write_results(series):
    """Scores a series and writes ergebnis.jsonl and zusammenfassung.md."""
    series = Path(series)
    results = results_of(series)
    write_text(series / "ergebnis.jsonl",
               "".join(json.dumps(r, ensure_ascii=False) + "\n" for r in results))
    verdicts = majority(results)
    write_text(series / "zusammenfassung.md", summary(series.name, verdicts))
    return verdicts


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("reihe")
    parser.add_argument("--gegen", help="Vergleichsreihe, etwa der Ausgangsstand")
    args = parser.parse_args()
    for series in filter(None, (args.reihe, args.gegen)):
        if not (Path(series) / "laeufe").is_dir():
            sys.exit(f"Abbruch: {series} ist keine Messreihe (Ordner laeufe/ fehlt).")
    verdicts = write_results(args.reihe)
    print(summary(Path(args.reihe).name, verdicts))
    if args.gegen:
        text = comparison(verdicts, majority(results_of(args.gegen)))
        write_text(Path(args.reihe) / "vergleich.md", text)
        print(text)


if __name__ == "__main__":
    main()
