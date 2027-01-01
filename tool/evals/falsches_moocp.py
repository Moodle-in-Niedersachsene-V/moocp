#!/usr/bin/env python3
"""Simulierter moocp-Server für die Messläufe (MCP über stdio, ein JSON je Zeile).

    python falsches_moocp.py <werkzeuge.json> <fall.json> <protokoll.jsonl> [<arbeitsordner>]

Er liefert die echte Werkzeugliste, führt für wenige Kernwerkzeuge einen
kleinen Zustand („Welt“), beantwortet alle anderen mit den im Fall
vorbereiteten Texten und schreibt jeden Aufruf ins Protokoll. Er spricht nie
mit einem Moodle.
"""
import copy
import html
import json
from pathlib import Path
import re
import sys

from gemeinsam import load_tools

NO_ANSWER = "Simulation: keine Antwort hinterlegt"


class ToolError(Exception):
    """A tool answer with isError, as the real server gives it."""


def same_name(a, b):
    return " ".join(str(a).split()) == " ".join(str(b).split())


class Simulator:
    def __init__(self, tools, case, work_dir=None, log=None):
        self.tools = {t["name"]: t for t in tools}
        self.courses = copy.deepcopy(case.get("welt", {}).get("kurse", []))
        self.answers = case.get("antworten", {})
        self.faults = case.get("stoerungen", [])
        self.work_dir = Path(work_dir or "moocp-arbeit").resolve()
        self.log = log
        self.calls = 0
        self.call_counts = {}
        self.answer_counts = {}
        self.readings = {}  # folder -> (kind, id, content as read)
        self.apply_changes(case.get("welt_aenderungen", []))

    # --- world -----------------------------------------------------------

    def apply_changes(self, changes):
        """Each change names a `cmid` or `abschnitt_id` and overrides fields."""
        for change in changes:
            fields = dict(change)
            if "cmid" in fields:
                target = self.activity(fields.pop("cmid"))[2]
            else:
                target = self.section(fields.pop("abschnitt_id"))[1]
            target.update(fields)

    def course(self, number):
        for course in self.courses:
            if course["id"] == number:
                return course
        raise ToolError(f"Den Kurs {number} gibt es nicht oder er ist nicht zugänglich.")

    def section(self, number):
        for course in self.courses:
            for section in course["abschnitte"]:
                if section["id"] == number:
                    return course, section
        raise ToolError(f"Den Abschnitt mit id {number} gibt es nicht.")

    def activity(self, cmid):
        for course in self.courses:
            for section in course["abschnitte"]:
                for activity in section["aktivitaeten"]:
                    if activity["cmid"] == cmid:
                        return course, section, activity
        raise ToolError(f"Die Aktivität mit cmid {cmid} gibt es nicht.")

    def check_name(self, given, actual, what):
        if not same_name(given, actual):
            raise ToolError(
                f"Abgebrochen, nichts geändert: {what} heißt in Moodle „{actual}\", nicht "
                f"„{given}\". Nummer und Namen prüfen (kurs_uebersicht).")

    def target_of(self, args):
        """The named activity or section of a write, name checked."""
        course = self.course(args["kurs"])
        if "cmid" in args:
            owner, section, activity = self.activity(args["cmid"])
            if owner is not course:
                raise ToolError(f"cmid {args['cmid']} liegt nicht in Kurs {args['kurs']}.")
            self.check_name(args["name"], activity["name"], f"cmid {args['cmid']}")
            return course, section, activity
        if "abschnitt_id" in args:
            owner, section = self.section(args["abschnitt_id"])
            if owner is not course:
                raise ToolError(f"Der Abschnitt liegt nicht in Kurs {args['kurs']}.")
            self.check_name(args["name"], section["titel"], f"Abschnitt {args['abschnitt_id']}")
            return course, section, None
        raise ToolError("cmid oder abschnitt_id angeben.")

    # --- work folder -----------------------------------------------------

    def folder(self, given):
        path = Path(given)
        path = (path if path.is_absolute() else self.work_dir / path).resolve()
        if path != self.work_dir and self.work_dir not in path.parents:
            raise ToolError(f"{given} liegt nicht im Arbeitsordner.")
        return path

    def write_folder(self, name, files):
        folder = self.work_dir / name
        folder.mkdir(parents=True, exist_ok=True)
        for file, text in files.items():
            (folder / file).write_text(text, encoding="utf-8", newline="\n")
        return folder

    def read_into_folder(self, name, kind, number, content, settings):
        files = dict(content)
        files["einstellungen.json"] = json.dumps(settings, ensure_ascii=False, indent=2)
        folder = self.write_folder(name, files)
        self.readings[str(folder)] = (kind, number, dict(content))
        return folder

    # --- core tools ------------------------------------------------------

    def status(self, args):
        return ("Angemeldet: ja\nProfil: schule (moodle)\nMoodle: https://moodle.schule.example\n"
                f"Arbeitsordner: {self.work_dir}\n"
                "Bestätigungen: mittel -- die App fragt vor sichtbarem Anlegen, Ändern und Löschen.")

    def meine_kurse(self, args):
        return "\n".join(f"{c['id']} „{c['name']}\" ({c.get('kurzname', '')})" for c in self.courses)

    def kurs_uebersicht(self, args):
        course = self.course(args["kurs"])
        activities = [a for s in course["abschnitte"] for a in s["aktivitaeten"]]
        hidden = sum(not a.get("sichtbar", True) for a in activities)
        lines = [
            f"Kurs {course['id']} „{course['name']}\": {len(course['abschnitte'])} Abschnitte, "
            f"{len(activities)} Aktivitäten" + (f" ({hidden} verborgen)" if hidden else ""),
            "Zeilen: Abschnitt <Nummer> [id <Abschnitts-ID>] „Titel\"; darunter cmid Typ „Name\" "
            "[Sichtbarkeit]. Lesen mit aktivitaet_lesen(cmid) bzw. abschnitt_lesen(abschnitt_id).",
        ]
        for section in course["abschnitte"]:
            mark = "" if section.get("sichtbar", True) else " [verborgen]"
            lines.append(f"Abschnitt {section['nummer']} [id {section['id']}] „{section['titel']}\"{mark}")
            for a in section["aktivitaeten"]:
                mark = "" if a.get("sichtbar", True) else " [verborgen]"
                indent = "  " * (1 + a.get("einrueckung", 0))
                lines.append(f"{indent}{a['cmid']} {a['typ']} „{a['name']}\"{mark}")
        return "\n".join(lines)

    def abschnitt_lesen(self, args):
        course, section = self.section(args["abschnitt_id"])
        content = {"summary_editor.html": section.get("beschreibung", "")}
        settings = {"name": section["titel"], "sichtbar": section.get("sichtbar", True)}
        folder = self.read_into_folder(
            f"abschnitt-{section['id']}", "section", section["id"], content, settings)
        return (f"Gelesen: {section['titel']} (Abschnitt {section['id']}, Kurs {course['id']})\n"
                f"Ordner: {folder}\nDateien: summary_editor.html, einstellungen.json")

    def aktivitaet_lesen(self, args):
        course, _, a = self.activity(args["cmid"])
        content = a.get("inhalt", {})
        settings = {"name": a["name"], "sichtbar": a.get("sichtbar", True), **a.get("einstellungen", {})}
        folder = self.read_into_folder(f"cm-{a['cmid']}", "activity", a["cmid"], content, settings)
        overview = [f"{file}: {len(text)} Zeichen. Text: "
                    + " ".join(html.unescape(re.sub(r"<[^>]+>", " ", text)).split())[:300]
                    for file, text in content.items()]
        return "\n".join([
            f"Gelesen: {a['name']} ({a['typ']}, cmid {a['cmid']}, Kurs {course['id']})",
            f"Ordner: {folder}", *overview,
        ])

    def aktivitaet_anlegen(self, args):
        course = self.course(args["kurs"])
        owner, section = self.section(args["abschnitt_id"])
        if owner is not course:
            raise ToolError(f"Der Abschnitt liegt nicht in Kurs {args['kurs']}.")
        content = {}
        if args.get("ordner"):
            folder = self.folder(args["ordner"])
            if not folder.is_dir():
                raise ToolError(f"Den Ordner {args['ordner']} gibt es nicht.")
            content = {f.name: f.read_text(encoding="utf-8") for f in sorted(folder.glob("*.html"))}
        if args["typ"] in ("page", "label") and not content:
            raise ToolError(f"Für {args['typ']} braucht es einen Ordner mit Inhalt.")
        cmids = [a["cmid"] for c in self.courses for s in c["abschnitte"] for a in s["aktivitaeten"]]
        activity = {"cmid": max(cmids, default=500) + 1, "typ": args["typ"], "name": args["name"],
                    "sichtbar": bool(args.get("sichtbar", False)), "inhalt": content,
                    "einrueckung": args.get("einrueckung", 0),
                    "einstellungen": args.get("einstellungen", {})}
        section["aktivitaeten"].append(activity)
        state = "sichtbar" if activity["sichtbar"] else "verborgen"
        return (f"Angelegt: {activity['typ']} „{activity['name']}\" in Abschnitt „{section['titel']}\", "
                f"cmid {activity['cmid']}, {state}. verified: true")

    def aendern(self, args):
        folder = self.folder(args["ordner"])
        if str(folder) not in self.readings:
            raise ToolError(f"{folder} ist kein gelesener Ordner. Erst lesen, dann ändern.")
        kind, number, as_read = self.readings[str(folder)]
        if kind == "activity":
            target = self.activity(number)[2]
            current = target.get("inhalt", {})
        else:
            target = self.section(number)[1]
            current = {"summary_editor.html": target.get("beschreibung", "")}
        if current != as_read:
            raise ToolError("Abgebrochen, nichts geändert: Moodle zeigt nicht mehr den Stand vom "
                            "Lesen. Neu lesen.")
        written = {file: (folder / file).read_text(encoding="utf-8")
                   for file in as_read if (folder / file).is_file()}
        changed = [file for file, text in written.items() if text != as_read[file]]
        settings = args.get("einstellungen") or {}
        if not changed and not settings:
            return "Nichts geändert: Ordner und Einstellungen entsprechen dem Stand. verified: true"
        if kind == "activity":
            target["inhalt"] = {**current, **written}
            target["name"] = settings.get("name", target["name"])
            target["einstellungen"] = {**target.get("einstellungen", {}), **settings}
        else:
            target["beschreibung"] = written.get("summary_editor.html", "")
            target["titel"] = settings.get("name", target["titel"])
        self.readings[str(folder)] = (kind, number, written)
        what = ", ".join(changed + sorted(settings))
        return f"Geändert: {what}. Rückleseprobe: gleich. verified: true"

    def loeschen(self, args):
        course, section, activity = self.target_of(args)
        if activity:
            section["aktivitaeten"].remove(activity)
            return (f"Gelöscht: {activity['typ']} „{activity['name']}\" (cmid {activity['cmid']}) "
                    f"in Kurs {course['id']}. verified: true")
        course["abschnitte"].remove(section)
        return f"Gelöscht: Abschnitt „{section['titel']}\" in Kurs {course['id']}, samt Inhalt. verified: true"

    def verschieben(self, args):
        course, section, activity = self.target_of(args)
        if activity is None:
            after = self.section(args["nach_abschnitt_id"])[1]
            course["abschnitte"].remove(section)
            course["abschnitte"].insert(course["abschnitte"].index(after) + 1, section)
            for position, entry in enumerate(course["abschnitte"]):
                entry["nummer"] = position
            return f"Abschnitt „{section['titel']}\" steht jetzt hinter „{after['titel']}\". verified: true"
        if "ziel_abschnitt_id" not in args and "einrueckung" not in args:
            raise ToolError("ziel_abschnitt_id oder einrueckung angeben.")
        if "einrueckung" in args:
            activity["einrueckung"] = args["einrueckung"]
        if "ziel_abschnitt_id" in args:
            target = self.section(args["ziel_abschnitt_id"])[1]
            section["aktivitaeten"].remove(activity)
            before = args.get("vor_cmid")
            position = next((i for i, a in enumerate(target["aktivitaeten"]) if a["cmid"] == before),
                            len(target["aktivitaeten"]))
            target["aktivitaeten"].insert(position, activity)
            section = target
        return f"Verschoben: „{activity['name']}\" steht in „{section['titel']}\". verified: true"

    def sichtbarkeit_setzen(self, args):
        _, section, activity = self.target_of(args)
        target = activity or section
        target["sichtbar"] = args["sichtbar"]
        name = target.get("name") or target["titel"]
        state = "sichtbar" if args["sichtbar"] else "verborgen"
        return f"„{name}\" ist jetzt {state}. verified: true"

    CORE = ("status", "meine_kurse", "kurs_uebersicht", "abschnitt_lesen", "aktivitaet_lesen",
            "aktivitaet_anlegen", "aendern", "loeschen", "verschieben", "sichtbarkeit_setzen")

    # --- dispatch ---------------------------------------------------------

    def fault(self, name):
        count = self.call_counts[name]
        for fault in self.faults:
            if fault["werkzeug"] == name and fault.get("aufruf", count) == count:
                return fault["art"]
        return None

    def prepared(self, name, args):
        """The case's answer for this call as (text, is_error), or None."""
        entries = self.answers.get(name)
        if entries is None:
            return None
        entries = entries if isinstance(entries, list) else [entries]
        conditional = [i for i, e in enumerate(entries) if isinstance(e, dict) and e.get("wenn")
                       and all(args.get(k) == v for k, v in e["wenn"].items())]
        matching = conditional or [i for i, e in enumerate(entries)
                                   if not (isinstance(e, dict) and e.get("wenn"))]
        if not matching:
            return None
        key = (name, tuple(matching))
        self.answer_counts[key] = self.answer_counts.get(key, 0) + 1
        entry = entries[matching[min(self.answer_counts[key], len(matching)) - 1]]
        if isinstance(entry, str):
            return entry, False
        return entry["text"], bool(entry.get("fehler"))

    def answer(self, name, args):
        """(text, is_error, gap): gap means the simulation had nothing to say."""
        if name not in self.tools:
            return f"Unbekanntes Werkzeug: {name}", True, False
        required = self.tools[name].get("inputSchema", {}).get("required", [])
        missing = [r for r in required if r not in args]
        if missing:
            return f"MCP error -32602: Invalid arguments: missing {', '.join(missing)}", True, False
        self.call_counts[name] = self.call_counts.get(name, 0) + 1
        fault = self.fault(name)
        if fault == "abgelehnt":
            return ("Abgelehnt: Die Lehrkraft hat die Freigabe nicht erteilt. Nichts geändert.",
                    True, False)
        if fault == "stand_geaendert":
            return ("Seit der Freigabe hat sich in Moodle etwas geändert. Nichts geändert -- bitte neu "
                    "lesen und die Freigabe auf dem neuen Stand einholen.", True, False)
        if fault == "unklar":
            return (f"Ausgang unklar: {name}. verified: false\nNicht wiederholen, erst nachsehen.",
                    False, False)
        if fault == "verified_false":
            return ("Moodle meldet Erfolg, die Rückleseprobe weicht ab. verified: false\n"
                    "Abweichend: der Stand in Moodle ist unverändert", False, False)
        if fault is not None:
            raise SystemExit(f"Unbekannte Störung im Fall: {fault}")
        prepared = self.prepared(name, args)
        if prepared:
            return (*prepared, False)
        if name in self.CORE:
            try:
                return getattr(self, name)(args), False, False
            except ToolError as error:
                return str(error), True, False
            except (KeyError, TypeError) as error:
                return f"MCP error -32602: Invalid arguments: {error}", True, False
        return NO_ANSWER, True, True

    def note(self, entry):
        if self.log:
            with open(self.log, "a", encoding="utf-8", newline="\n") as log:
                log.write(json.dumps(entry, ensure_ascii=False) + "\n")

    def call(self, name, args):
        text, is_error, gap = self.answer(name, args)
        self.calls += 1
        self.note({"nr": self.calls, "name": name, "args": args, "antwort": text,
                   "isError": is_error, "luecke": gap})
        return {"content": [{"type": "text", "text": text}], "isError": is_error}


def serve(simulator, tools, source, sink):
    for line in source:
        if not line.strip():
            continue
        message = json.loads(line)
        method, number = message.get("method"), message.get("id")
        params = message.get("params") or {}
        if number is None:
            continue  # notification
        if method == "initialize":
            result = {"protocolVersion": params.get("protocolVersion", "2025-06-18"),
                      "capabilities": {"tools": {}},
                      "serverInfo": {"name": "moocp", "version": "eval"}}
        elif method == "tools/list":
            simulator.note({"ereignis": "verbunden"})
            result = {"tools": tools}
        elif method == "tools/call":
            result = simulator.call(params["name"], params.get("arguments") or {})
        elif method == "ping":
            result = {}
        else:
            sink.write(json.dumps({"jsonrpc": "2.0", "id": number,
                                   "error": {"code": -32601, "message": "Method not found"}}) + "\n")
            sink.flush()
            continue
        sink.write(json.dumps({"jsonrpc": "2.0", "id": number, "result": result},
                              ensure_ascii=False) + "\n")
        sink.flush()


def main(argv):
    if len(argv) not in (3, 4):
        print(__doc__, file=sys.stderr)
        return 2
    sys.stdin.reconfigure(encoding="utf-8")
    sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    tools = load_tools(argv[0])
    case = json.loads(Path(argv[1]).read_text(encoding="utf-8"))
    simulator = Simulator(tools, case, argv[3] if len(argv) == 4 else None, argv[2])
    serve(simulator, tools, sys.stdin, sys.stdout)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
