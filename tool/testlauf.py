#!/usr/bin/env python3
"""MCP-Einträge und Skills für die zweite Instanz, nur im Arbeitsordner des
Testlaufs (tool/linux_start.sh, tool/linux_ende.sh).

    python3 tool/testlauf.py pruefen <ordner> <instanz> <normale einstellungen.json>
    python3 tool/testlauf.py einrichten <ordner> <instanz> <bundle> <einstellungen.json der Instanz>
    python3 tool/testlauf.py aufraeumen <ordner>

Geschrieben wird nur in <ordner>, nie in die Konfiguration des Benutzers. Was
das Skript angelegt hat, steht dort in moocp-testlauf.json; aufgeräumt wird nur
das. Server heißen `<instanz>-<mcp-name>`, Skills `<instanz>-<skill>`: In
Claude Code gewinnt bei gleichem Namen der Skill des Benutzers, darum das
Präfix; die Originale sind in Sitzungen dieses Ordners abgeschaltet."""

import json
import os
from pathlib import Path
import re
import shlex
import sys
import zipfile

from testinstanz_einstellungen import bindungen_aus, ergaenzen, profile_aus

MERKDATEI = "moocp-testlauf.json"
# Wie clientZeitlimit in lib/einrichtung.dart: Freigaben dürfen länger dauern
# als das Zeitlimit der KI-Werkzeuge.
ZEITLIMIT = 3900
FESTE = (".mcp.json", ".claude/settings.local.json", ".codex/config.toml", "codex.sh")


def abbruch(meldung):
    print(f"START-FEHLT: {meldung}", file=sys.stderr)
    sys.exit(2)


def angelegt(ordner):
    try:
        return json.loads((ordner / MERKDATEI).read_text(encoding="utf-8"))["dateien"]
    except FileNotFoundError:
        return []


def verknuepfte(ordner, dateien):
    """Ein verlinktes `.claude` oder `.codex` führte aus dem Ordner hinaus."""
    da = sorted({str(p) for d in dateien for p in Path(d).parents if (ordner / p).is_symlink()})
    if da:
        abbruch(f"In {ordner} ist {', '.join(da)} eine Verknüpfung; nichts geändert.")


def fremde(ordner, dateien):
    verknuepfte(ordner, dateien)
    eigene = set(angelegt(ordner))
    da = [d for d in dateien if d not in eigene and os.path.lexists(ordner / d)]
    if da:
        abbruch(f"{ordner} enthält schon {', '.join(da)}, nicht von diesem Skript; nichts geändert.")


def mcp_namen(profile):
    return [p.get("mcpName") or "moodle" for p in profile]


def pruefen(ordner, instanz, normal_pfad):
    normal = profile_aus(normal_pfad)
    instanz_pfad = os.path.join(os.path.dirname(os.path.dirname(normal_pfad)),
                                f"moocp-{instanz}", "einstellungen.json")
    # Die Profile, die die Instanz nach tool/testinstanz_einstellungen.py hat.
    kuenftig = ergaenzen(normal, profile_aus(instanz_pfad), bindungen_aus(os.environ))
    normale = set(mcp_namen(normal.get("profile") or []))
    for name in mcp_namen(kuenftig["profile"]):
        if f"{instanz}-{name}" in normale:
            abbruch(f"Der Testserver hieße „{instanz}-{name}“ wie ein Server der normalen App; "
                    "anderes MOOCP_INSTANZ wählen.")
    fremde(ordner, FESTE)


def toml(wert):
    return json.dumps(wert, ensure_ascii=False)


def skill_dateien(bundle, instanz):
    """Die Skills des Testbaus als Dateien, unter ihrem Testnamen."""
    pakete = sorted((bundle / "data" / "flutter_assets" / "skills" / "dist").glob("*.skill"))
    if not pakete:
        abbruch(f"Der Bau {bundle} bringt keine Skills mit.")
    originale = [p.stem for p in pakete]
    hinweis = (f"\nTestkopie des Testbaus: Wo die Skills {', '.join(originale)} genannt sind, "
               f"gelten die mit dem Präfix `{instanz}-`; die MCP-Server dazu heißen ebenso `{instanz}-…`.\n")
    dateien = {}
    for paket in pakete:
        with zipfile.ZipFile(paket) as z:
            for eintrag in z.namelist():
                teile = eintrag.split("/")
                if eintrag.endswith("/") or ".." in teile or teile[0] != paket.stem:
                    continue
                inhalt = z.read(eintrag)
                if teile[1:] == ["SKILL.md"]:
                    text = re.sub(r"(?m)^name: .*$", f"name: {instanz}-{paket.stem}", inhalt.decode("utf-8"), count=1)
                    inhalt = re.sub(r"\A(---\n.*?\n---\n)", lambda m: m[1] + hinweis, text, count=1,
                                    flags=re.S).encode("utf-8")
                for werkzeug in (".claude", ".codex"):
                    dateien["/".join([werkzeug, "skills", f"{instanz}-{paket.stem}", *teile[1:]])] = inhalt
    return originale, dateien


def einrichten(ordner, instanz, bundle, instanz_pfad):
    profile = profile_aus(instanz_pfad).get("profile") or []
    if not profile:
        abbruch("Die Testinstanz hat kein Profil; es gibt nichts einzutragen.")
    umgebung = {"MOOCP_INSTANZ": instanz}
    # Brücke und App müssen dieselben Ordner sehen; manche Werkzeuge reichen die
    # Umgebung nicht an ihre MCP-Server weiter.
    for name in ("XDG_CONFIG_HOME", "XDG_RUNTIME_DIR"):
        if os.environ.get(name):
            umgebung[name] = os.environ[name]
    bruecke = str(bundle / "moocp-bruecke")
    server = {f"{instanz}-{name}": ["--profil", name] for name in mcp_namen(profile)}
    originale, dateien = skill_dateien(bundle, instanz)

    mcp = {name: {"type": "stdio", "command": bruecke, "args": args, "env": umgebung,
                  "timeout": ZEITLIMIT * 1000} for name, args in server.items()}
    codex = "".join(
        f"[mcp_servers.{toml(name)}]\ncommand = {toml(bruecke)}\nargs = {toml(args)}\n"
        f"env = {{ {', '.join(f'{k} = {toml(v)}' for k, v in umgebung.items())} }}\n"
        f"tool_timeout_sec = {ZEITLIMIT}\n\n" for name, args in server.items())
    # Vertrauen und abgeschaltete Skills nur für diesen Aufruf, nicht in ~/.codex.
    aus = ",".join(f"{{name={toml(n)},enabled=false}}" for n in originale)
    start = ["codex", "-C", str(ordner),
             "-c", f"projects={{{toml(str(ordner))}={{trust_level=\"trusted\"}}}}",
             "-c", f"skills.config=[{aus}]"]
    dateien.update({
        ".mcp.json": json.dumps({"mcpServers": mcp}, indent=2).encode(),
        ".claude/settings.local.json": json.dumps(
            {"enabledMcpjsonServers": list(server), "skillOverrides": {n: "off" for n in originale}},
            indent=2).encode(),
        ".codex/config.toml": codex.encode(),
        "codex.sh": f'#!/usr/bin/env bash\nexec {shlex.join(start)} "$@"\n'.encode(),
    })

    fremde(ordner, dateien)
    ordner.mkdir(mode=0o700, parents=True, exist_ok=True)
    # Zuerst merken: Auch ein abgebrochener Lauf lässt sich dann aufräumen.
    neu = ordner / f"{MERKDATEI}.neu"
    neu.write_text(
        json.dumps({"bundle": str(bundle), "dateien": sorted(set(dateien) | set(angelegt(ordner)))}),
        encoding="utf-8")
    neu.replace(ordner / MERKDATEI)
    for name, inhalt in dateien.items():
        (ordner / name).parent.mkdir(parents=True, exist_ok=True)
        (ordner / name).write_bytes(inhalt)


def aufraeumen(ordner):
    dateien = angelegt(ordner)
    verknuepfte(ordner, dateien)
    for name in dateien:
        (ordner / name).unlink(missing_ok=True)
    # Nur Ordner, die dadurch leer wurden.
    eltern = {p for name in dateien for p in Path(name).parents if p.parts}
    for p in sorted(eltern, key=lambda p: len(p.parts), reverse=True):
        try:
            (ordner / p).rmdir()
        except OSError:
            pass
    (ordner / f"{MERKDATEI}.neu").unlink(missing_ok=True)
    (ordner / MERKDATEI).unlink(missing_ok=True)


def main():
    befehl, ordner, *rest = sys.argv[1:]
    ordner = Path(ordner).resolve()
    if befehl == "pruefen":
        pruefen(ordner, rest[0], rest[1])
    elif befehl == "einrichten":
        einrichten(ordner, rest[0], Path(rest[1]).resolve(), rest[2])
    elif befehl == "aufraeumen":
        aufraeumen(ordner)
    else:
        sys.exit(f"Unbekannter Befehl: {befehl}")


if __name__ == "__main__":
    main()
