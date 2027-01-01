#!/usr/bin/env python3
"""Lässt die Fälle gegen den simulierten Server laufen (`claude -p`, Abo).

    python lauf.py --ergebnisse <ordner> --reihe ausgang [--faelle a,b] [--bereich x]
                   [--gruppe arbeit|reserve] [--regel R1] [--modelle sonnet,haiku]
                   [--wiederholungen 3] [--parallel 4] [--golden-pruefen]

Eine Messreihe hält einen Stand fest: Skills und Werkzeugliste werden beim
ersten Aufruf in `<ergebnisse>/<reihe>/` abgelegt und danach wiederverwendet.
Ein neuer Stand bekommt eine neue Reihe. Vorhandene, gemessene Läufe werden
übersprungen; ein erneuter Aufruf holt nur Fehlendes nach.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import datetime
import hashlib
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import uuid

import bewerten
from gemeinsam import (GOLDEN, HERE, REPO, build_skills, load_tools, outside_checkout, read_json,
                       read_lines, results_folder, write_json)
import groessen

CASES = HERE / "faelle"
WORLDS = HERE / "welten"
RULES = HERE / "regeln.jsonl"
ALLOWED = "mcp__moodle,Skill,Read(./**),Glob,Grep,ToolSearch,Write(./**),Edit(./**)"
# The CLI lets harmless shell commands pass even in `dontAsk`. A hook that exits
# with 2 keeps these tools visible and blocks every call.
BLOCKING = {"hooks": {"PreToolUse": [{"matcher": "Bash|PowerShell|WebFetch|WebSearch",
                                      "hooks": [{"type": "command", "command": "exit 2"}]}]}}


# --- cases --------------------------------------------------------------------

def load_cases(folder=CASES):
    cases = []
    for file in sorted(Path(folder).glob("*.ndjson")):
        cases += read_lines(file)
    ids = [c["id"] for c in cases]
    twice = sorted({i for i in ids if ids.count(i) > 1})
    if twice:
        sys.exit(f"Abbruch: doppelte Fall-IDs: {', '.join(twice)}")
    return cases


def rule_problems(cases, rules):
    """Rules without a case and cases naming a rule that does not exist."""
    known = {r["id"] for r in rules}
    ids = {c["id"] for c in cases}
    used = {rule for c in cases for rule in c.get("regeln", [])}
    problems = [f"Regel {r['id']} hat keinen Fall" for r in rules
                if r["id"] not in used and not ids & set(r.get("faelle", []))]
    problems += [f"Regel {r['id']} nennt den unbekannten Fall {f}" for r in rules
                 for f in r.get("faelle", []) if f not in ids]
    problems += [f"Fall {c['id']} nennt die unbekannte Regel {rule}" for c in cases
                 for rule in c.get("regeln", []) if rule not in known]
    return problems


def select(cases, args, rules):
    wanted = set(filter(None, (args.faelle or "").split(",")))
    unknown = wanted - {c["id"] for c in cases}
    if unknown:
        sys.exit(f"Abbruch: unbekannte Fälle: {', '.join(sorted(unknown))}")
    ruled = {f for r in rules if r["id"] == args.regel for f in r.get("faelle", [])}
    return [c for c in cases
            if (not wanted or c["id"] in wanted)
            and (not args.bereich or c.get("bereich") == args.bereich)
            and (not args.gruppe or c.get("gruppe") == args.gruppe)
            and (not args.regel or args.regel in c.get("regeln", []) or c["id"] in ruled)]


def with_world(case):
    """The case with its world filled in, as the simulator reads it."""
    return {**case, "welt": read_json(WORLDS / f"{case['welt']}.json")}


def checksum(tools, skills, case):
    digest = hashlib.sha256()
    digest.update(json.dumps([tools, case], ensure_ascii=False, sort_keys=True).encode("utf-8"))
    for file in sorted(Path(skills).rglob("*")):
        if file.is_file():
            digest.update(file.relative_to(skills).as_posix().encode("utf-8") + b"\0")
            digest.update(file.read_bytes())
    return digest.hexdigest()[:16]


# --- run folder and process ---------------------------------------------------

def inside(folder, parent):
    return any(os.path.samefile(p, parent) for p in (folder, *folder.parents) if p.exists())


def run_root(argument):
    """Where the throwaway folders go.

    Not below the home folder: the CLI takes `.claude/skills` and `CLAUDE.md`
    of every folder above the working folder for the project's own.
    """
    if argument:
        root = outside_checkout(argument, "Der Laufordner")
    else:
        root = Path(tempfile.gettempdir()).resolve()
        if inside(root, Path.home()) and os.environ.get("PUBLIC"):
            root = Path(os.environ["PUBLIC"]).resolve()
        root = root / "moocp-evals"
    if inside(root, Path.home()):
        sys.exit(f"Abbruch: Der Laufordner {root} liegt im Benutzerordner; die CLI läse dort eigene "
                 "Skills mit. Mit --laufordner einen Ordner außerhalb nennen.")
    for folder in (root, *root.parents):
        for name in ("CLAUDE.md", "CLAUDE.local.md", ".claude"):
            if (folder / name).exists():
                sys.exit(f"Abbruch: {folder / name} würde in die Läufe hineinwirken.")
    root.mkdir(parents=True, exist_ok=True)
    return root


def child_environment():
    """No API key (runs go over the subscription) and nothing of a surrounding session."""
    env = {k: v for k, v in os.environ.items()
           if k not in ("ANTHROPIC_API_KEY", "CLAUDECODE", "CLAUDE_EFFORT")
           and (not k.startswith("CLAUDE_CODE_") or k == "CLAUDE_CODE_OAUTH_TOKEN"
                or k == "CLAUDE_CODE_GIT_BASH_PATH")}
    env["CLAUDE_CODE_DISABLE_AUTO_MEMORY"] = "1"
    # Wait for the simulated server, or the first turn starts without its tools.
    env["MCP_CONNECTION_NONBLOCKING"] = "0"
    return env


def command(claude, model, mcp, settings):
    return [claude, "-p", "--model", model, "--strict-mcp-config", "--mcp-config", str(mcp),
            "--setting-sources", "project", "--settings", str(settings),
            "--no-session-persistence", "--input-format", "stream-json",
            "--output-format", "stream-json", "--verbose", "--permission-mode", "dontAsk",
            "--allowedTools", ALLOWED, "--disallowedTools", "Task"]


def kill(process):
    """Ends our own child and what it started, by process id only."""
    if process.poll() is not None:
        return
    if os.name == "nt":
        subprocess.run(["taskkill", "/T", "/F", "/PID", str(process.pid)], capture_output=True)
    else:
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass


def init_problem(event, skills):
    """Why the session is not the one we built, or None."""
    servers = [s["name"] for s in event.get("mcp_servers", [])]
    if servers != ["moodle"] or event["mcp_servers"][0].get("status") == "failed":
        return f"MCP-Server der Sitzung: {event.get('mcp_servers')}"
    listed = event.get("skills", [])
    own = {p.name for p in Path(skills).iterdir() if p.is_dir()}
    user = Path.home() / ".claude" / "skills"
    foreign = {p.parent.name for p in user.glob("*/SKILL.md")} - own  # not synced/: the CLI has those names itself
    bad = sorted({s for s in listed if ":" in s or s in foreign or listed.count(s) > 1})
    if bad or event.get("plugins"):
        return f"fremde Skills oder Plugins: {bad or event.get('plugins')}"
    if not own <= set(listed):
        return f"Skills nicht gefunden: {sorted(own - set(listed))}"
    return None


def converse(process, dialog, events, skills, max_steps, stop):
    """Sends the user messages one after each `result`; returns why it is not measured."""
    def send(number):
        message = {"type": "user", "message": {"role": "user", "content": dialog[number]}}
        events.append({"type": "runner_nutzer", "nr": number + 1, "text": dialog[number]})
        process.stdin.write(json.dumps(message, ensure_ascii=False) + "\n")
        process.stdin.flush()

    send(0)
    sent, answered, steps, checked = 1, 0, 0, False
    for line in process.stdout:
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if event.get("subtype") == "thinking_tokens":
            continue
        events.append(event)
        if event.get("type") == "system" and event.get("subtype") == "init" and not checked:
            checked = True
            problem = init_problem(event, skills)
            if problem:
                return f"ungültiges init ({problem})"
        elif event.get("type") == "rate_limit_event":
            if event.get("rate_limit_info", {}).get("status") == "rejected":
                stop.set()
                return "Nutzungslimit"
        elif event.get("type") == "assistant":
            steps += sum(b.get("type") == "tool_use" for b in bewerten.blocks_of(event))
            if steps > max_steps:
                return f"abgebrochen nach {max_steps} Schritten"
        elif event.get("type") == "result":
            if event.get("is_error") or event.get("subtype") != "success":
                text = str(event.get("result") or event.get("subtype"))
                if "limit" in text.lower() or event.get("api_error_status") == 429:
                    stop.set()
                return f"Fehler der CLI: {text[:200]}"
            answered += 1
            if sent < len(dialog):
                send(sent)
                sent += 1
            else:
                process.stdin.close()
    if not checked:
        return "kein init-Ereignis"
    return None if answered == len(dialog) else "Abbruch vor dem letzten Ergebnis"


def usage_of(events):
    """What the CLI reports; `modelUsage` and the cost add up over the session."""
    results = [e for e in events if e.get("type") == "result"]
    if not results:
        return None
    last = results[-1]
    models = (last.get("modelUsage") or {}).values()
    fields = {"input_tokens": "inputTokens", "output_tokens": "outputTokens",
              "cache_read_tokens": "cacheReadInputTokens", "cache_creation_tokens": "cacheCreationInputTokens"}
    return {**{name: sum(m.get(key, 0) for m in models) for name, key in fields.items()},
            "cost_usd": last.get("total_cost_usd"), "num_turns": sum(r.get("num_turns", 0) for r in results)}


class Series:
    def __init__(self, folder, tools, options, claude, root):
        self.folder, self.tools, self.options = folder, tools, options
        self.claude, self.root = claude, root
        self.skills = folder / "skills"
        self.stop = threading.Event()
        self.processes = set()

    def run(self, job):
        case, model, number, digest, target = job
        if self.stop.is_set():
            return None
        base = self.root / uuid.uuid4().hex[:12]
        work, sim = base / "arbeit", base / "sim"
        sim.mkdir(parents=True)
        shutil.copytree(self.skills, work / ".claude" / "skills")
        write_json(sim / "fall.json", case)
        write_json(sim / "settings.json", BLOCKING)
        server = [str(HERE / "falsches_moocp.py"), str(self.folder / "werkzeuge.json"),
                  str(sim / "fall.json"), str(sim / "protokoll.jsonl"), str(work / "moocp-arbeit")]
        write_json(sim / "mcp.json", {"mcpServers": {"moodle": {"command": sys.executable, "args": server}}})
        events, reason, started = [], None, time.monotonic()
        with open(sim / "stderr.txt", "w+", encoding="utf-8", errors="replace") as errors:
            process = subprocess.Popen(
                command(self.claude, model, sim / "mcp.json", sim / "settings.json"), cwd=work,
                env=child_environment(), stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=errors,
                text=True, encoding="utf-8", errors="replace", start_new_session=os.name != "nt")
            self.processes.add(process)
            expired = threading.Event()
            timer = threading.Timer(self.options.zeitlimit, lambda: (expired.set(), kill(process)))
            timer.start()
            try:
                reason = converse(process, case["dialog"], events, self.skills,
                                  self.options.max_schritte, self.stop)
                if reason is None:
                    process.wait(timeout=60)
            except (OSError, subprocess.TimeoutExpired) as error:
                reason = f"Abbruch: {error}"
            finally:
                timer.cancel()
                kill(process)
                process.wait()
                self.processes.discard(process)
            errors.seek(0)
            stderr = errors.read()[-2000:]
        if expired.is_set():
            reason = f"Zeitüberschreitung ({self.options.zeitlimit} s)"
        log = sim / "protokoll.jsonl"
        entries = read_lines(log) if log.exists() else []
        if reason is None and not any(e.get("ereignis") == "verbunden" for e in entries):
            reason = "simulierter Server nicht verbunden"
        record = {
            "fall": case["id"], "modell": model, "wiederholung": number, "pruefsumme": digest,
            "status": bewerten.UNMEASURED if reason else "gemessen", "grund": reason,
            "beginn": datetime.datetime.now().isoformat(timespec="seconds"),
            "dauer_s": round(time.monotonic() - started, 1), "verbrauch": usage_of(events),
            "fall_daten": case, "protokoll": [e for e in entries if "nr" in e],
            "ereignisse": events, "stderr": stderr,
        }
        write_json(target, record)
        shutil.rmtree(base, ignore_errors=True)
        return record


def check_golden():
    flutter = shutil.which("flutter")
    if not flutter:
        sys.exit("Abbruch: flutter nicht gefunden (--golden-pruefen).")
    if subprocess.run([flutter, "test", "test/werkzeugliste_golden_test.dart"], cwd=REPO).returncode:
        sys.exit("Abbruch: Die Werkzeugliste in test/daten/ passt nicht zum Code.")


def prepare(folder, extra_list):
    """Freezes skills and tool list of a series; returns the tool list."""
    folder.joinpath("laeufe").mkdir(parents=True, exist_ok=True)
    tools = load_tools(GOLDEN) + (load_tools(extra_list) if extra_list else [])
    frozen = folder / "werkzeuge.json"
    if not frozen.exists():
        write_json(frozen, tools)
    elif load_tools(frozen) != tools:
        print("Hinweis: Die Reihe behält ihre Werkzeugliste; der Checkout hat inzwischen eine andere.")
    if not (folder / "skills").is_dir():
        build_skills(folder / "skills")
    tools = load_tools(frozen)
    if not (folder / "reihe.json").exists():
        commit = subprocess.run(["git", "rev-parse", "--short", "HEAD"], cwd=REPO,
                                capture_output=True, text=True).stdout.strip()
        write_json(folder / "reihe.json", {
            "reihe": folder.name, "begonnen": datetime.datetime.now().isoformat(timespec="seconds"),
            "commit": commit, "groessen": groessen.measure(tools, folder / "skills")})
    return tools


def parse(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--ergebnisse", help="Ergebnisordner außerhalb des Checkouts "
                        "(oder MOOCP_EVAL_ERGEBNISSE)")
    parser.add_argument("--reihe", default=datetime.datetime.now().strftime("reihe-%Y%m%d-%H%M"))
    parser.add_argument("--modelle", "--model", default="sonnet,haiku")
    parser.add_argument("--wiederholungen", type=int, default=3)
    parser.add_argument("--parallel", type=int, default=4)
    parser.add_argument("--faelle", help="Fall-IDs, durch Komma getrennt")
    parser.add_argument("--bereich")
    parser.add_argument("--gruppe", choices=["arbeit", "reserve"])
    parser.add_argument("--regel")
    parser.add_argument("--zeitlimit", type=int, default=600, help="Sekunden je Lauf")
    parser.add_argument("--max-schritte", type=int, default=40, help="Abbruch eines Laufs")
    parser.add_argument("--zusatzliste", help="weitere Werkzeuge (JSON)")
    parser.add_argument("--laufordner", default=os.environ.get("MOOCP_EVAL_LAUFORDNER"),
                        help="Ordner für die Wegwerfordner, außerhalb des Benutzerordners")
    parser.add_argument("--golden-pruefen", action="store_true",
                        help="vorher den Golden-Test der Werkzeugliste laufen lassen")
    return parser.parse_args(argv)


def main():
    args = parse()
    results = results_folder(args.ergebnisse)
    root = run_root(args.laufordner)
    claude = shutil.which("claude")
    if not claude:
        sys.exit("Abbruch: claude nicht gefunden.")
    cases = load_cases()
    rules = read_lines(RULES)
    for problem in rule_problems(cases, rules):
        print(f"Regelprüfung: {problem}")
    chosen = select(cases, args, rules)
    if not chosen:
        sys.exit("Abbruch: keine Fälle ausgewählt.")
    if args.golden_pruefen:
        check_golden()
    folder = results / args.reihe
    tools = prepare(folder, args.zusatzliste)
    series = Series(folder, tools, args, claude, root)
    jobs = []
    for case in map(with_world, chosen):
        digest = checksum(tools, series.skills, case)
        for model in args.modelle.split(","):
            for number in range(1, args.wiederholungen + 1):
                target = folder / "laeufe" / f"{case['id']}__{model}__{number}.json"
                if target.exists():
                    old = read_json(target)
                    if old["pruefsumme"] == digest and not bewerten.unmeasured_reason(old):
                        continue
                jobs.append((case, model, number, digest, target))
    print(f"Reihe {folder}: {len(jobs)} Läufe")
    pool = ThreadPoolExecutor(max_workers=args.parallel)
    try:
        for future in as_completed([pool.submit(series.run, job) for job in jobs]):
            record = future.result()
            if record:
                usage = record["verbrauch"] or {}
                print(f"  {record['fall']} {record['modell']} {record['wiederholung']}: {record['status']} "
                      f"{record['grund'] or ''} ({record['dauer_s']} s, Ausgabe {usage.get('output_tokens')} "
                      f"Tokens)", flush=True)
    finally:
        series.stop.set()
        for process in list(series.processes):
            kill(process)
        pool.shutdown(cancel_futures=True)
    missing = sum(not job[-1].exists() for job in jobs)
    if missing:
        print(f"Abgebrochen (Nutzungslimit): {missing} Läufe fehlen noch.")
    verdicts = bewerten.write_results(folder)
    print(bewerten.summary(folder.name, verdicts))
    if any(v["ergebnis"] == bewerten.UNMEASURED for v in verdicts.values()):
        print("Nicht gemessene Läufe holt derselbe Aufruf mit derselben --reihe nach.")


if __name__ == "__main__":
    main()
