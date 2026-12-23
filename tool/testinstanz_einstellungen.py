#!/usr/bin/env python3
"""Legt in den Einstellungen der zweiten Instanz die Profile an, die die
Variablen des Testbetriebs binden (tool/linux_start.sh).

    python3 tool/testinstanz_einstellungen.py <normale einstellungen.json> <einstellungen.json der Instanz>

Übernommen wird je Kennung nur das Profil aus den normalen Einstellungen (Name,
Adresse, Servername, Anmeldeart), ohne Freigabestufe; fehlt es dort, entsteht
es aus der Bindung. Vorhandene Profile der Instanz bleiben, wie sie sind. Die
normalen Einstellungen werden nur gelesen, Zugangsdateien gar nicht."""

import json
import os
import sys


def profile_aus(pfad):
    try:
        with open(pfad, encoding="utf-8") as datei:
            return json.load(datei)
    except FileNotFoundError:
        return {}


def ergaenzen(normal, instanz, bindungen):
    profile = list(instanz.get("profile") or [])
    vorhanden = {p.get("kennung") for p in profile}
    quelle = {p.get("kennung"): p for p in normal.get("profile") or []}
    for kennung, bindung in bindungen.items():
        if kennung in vorhanden:
            continue
        if kennung in quelle:
            profil = {k: v for k, v in quelle[kennung].items()
                      if k in ("kennung", "name", "adresse", "mcpName", "port", "anmeldeart")}
        else:
            name = "Moodle" if kennung == "standard" else f"Test {kennung}"
            profil = {"kennung": kennung, "name": name, "adresse": bindung["address"],
                      "mcpName": "moodle" if kennung == "standard" else f"test-{kennung}".lower()}
        profile.append(profil)
    return {**instanz, "profile": profile}


def bindungen_aus(umgebung):
    """Wie lib/testzugang.dart: MOOCP_TESTZUGANG mit Adresse bindet „standard“."""
    bindungen = json.loads(umgebung.get("MOOCP_TESTZUGANG_PROFILE") or "{}")
    datei, adresse = umgebung.get("MOOCP_TESTZUGANG"), umgebung.get("MOOCP_TESTZUGANG_ADRESSE")
    if datei and adresse:
        bindungen.setdefault("standard", {"file": datei, "address": adresse})
    return bindungen


def main():
    normal_pfad, ziel = sys.argv[1], sys.argv[2]
    bindungen = bindungen_aus(os.environ)
    if not bindungen:
        return
    alt = profile_aus(ziel)
    neu = ergaenzen(profile_aus(normal_pfad), alt, bindungen)
    if neu == alt:
        return
    os.makedirs(os.path.dirname(ziel), mode=0o700, exist_ok=True)
    with open(os.open(ziel + ".neu", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as datei:
        json.dump(neu, datei, ensure_ascii=False, indent=2)
    os.replace(ziel + ".neu", ziel)


if __name__ == "__main__":
    main()
