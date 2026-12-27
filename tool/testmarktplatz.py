#!/usr/bin/env python3
"""Ein erfundener Marketplace in einem Ordner, zum Durchspielen von Update,
Rückruf und „eingestellt“ (docs/agents/testing.md). Die App liest ihn mit
MOOCP_TEST_GITHUB=<Ordner>/github statt GitHub (lib/update/testquelle.dart).

  python3 tool/testmarktplatz.py <Ordner> neu
  python3 tool/testmarktplatz.py <Ordner> version <plugin> <Version> [--rechte]
  python3 tool/testmarktplatz.py <Ordner> rueckruf <plugin> [Version ...]
  python3 tool/testmarktplatz.py <Ordner> eingestellt <plugin>
  python3 tool/testmarktplatz.py <Ordner> normal <plugin>

Die Plugins sind die beiden Beispiele des Repositorys: `beispiel` (mit
Programm, `neu` übersetzt es mit dart) und `merkblatt` (nur ein Skill). Die
Archive jeder Version liegen zusätzlich unter <Ordner>/dateien, für „Plugin aus
Datei installieren“.
"""

import hashlib
import json
import platform
import shutil
import subprocess
import sys
import zipfile
from pathlib import Path

BEISPIELE = Path(__file__).resolve().parent.parent / 'example'
PLUGINS = {
    'beispiel': ('example-plugin', ['BBS']),
    'merkblatt': ('example-skill-plugin', ['Grundschule']),
}
GRUND = 'Erfundener Grund zum Testen.'
# Die Zusatzadresse, die `--rechte` hinzufügt; die Seite gibt es nicht.
NEUES_RECHT = {'pattern': '/mod/beispiel/neu.php', 'access': 'lesen', 'reason': 'Erfunden, zum Testen der neuen Zustimmung.'}


def quelle(ordner: Path, name: str) -> Path:
    """Der Plugin-Ordner, aus dem die Archive entstehen."""
    return ordner / 'bau' / name


def liste_pfad(ordner: Path) -> Path:
    return ordner / 'github' / 'Moodle-in-Niedersachsene-V' / 'moocp-plugins' / 'moocp-plugins.json'


def archivname(name: str, beschreibung: dict) -> str:
    version = beschreibung['version']
    if 'program' not in beschreibung:
        return f'{name}_{version}.moocp'
    system = 'macos' if sys.platform == 'darwin' else 'linux'
    arch = 'arm64' if platform.machine() in ('arm64', 'aarch64') else 'x64'
    return f'{name}_{system}_{arch}_{version}.moocp'


def release(ordner: Path, name: str, version: str, rechte: bool) -> None:
    bau = quelle(ordner, name)
    beschreibung = json.loads((BEISPIELE / PLUGINS[name][0] / 'plugin.json').read_text('utf-8'))
    beschreibung['version'] = version
    if rechte:
        if 'program' not in beschreibung:
            sys.exit('--rechte geht nur bei einem Plugin mit Programm.')
        beschreibung['additionalAddresses'].append(NEUES_RECHT)
    text = json.dumps(beschreibung, ensure_ascii=False, indent=2)
    (bau / 'plugin.json').write_text(text, 'utf-8')

    dateien = ordner / 'dateien'
    dateien.mkdir(exist_ok=True)
    archiv = dateien / archivname(name, beschreibung)
    with zipfile.ZipFile(archiv, 'w', zipfile.ZIP_DEFLATED) as z:
        for datei in sorted(bau.rglob('*')):
            z.write(datei, datei.relative_to(bau))
    summe = f'{hashlib.sha256(archiv.read_bytes()).hexdigest()}  {archiv.name}\n'
    Path(f'{archiv}.sha256').write_text(summe, 'utf-8')

    # Der Ordner des Repositorys zeigt nur das neueste Release.
    ziel = ordner / 'github' / 'testmarkt' / name
    shutil.rmtree(ziel, ignore_errors=True)
    ziel.mkdir(parents=True)
    shutil.copy(archiv, ziel)
    shutil.copy(f'{archiv}.sha256', ziel)
    (ziel / 'plugin.json').write_text(text, 'utf-8')


def neu(ordner: Path) -> None:
    if ordner.exists() and any(ordner.iterdir()) and not liste_pfad(ordner).exists():
        sys.exit(f'{ordner} ist nicht leer und kein Testmarktplatz.')
    for teil in ('bau', 'github', 'dateien'):
        shutil.rmtree(ordner / teil, ignore_errors=True)
    subprocess.run(['bash', str(BEISPIELE / 'example-plugin' / 'bauen.sh'), str(quelle(ordner, 'beispiel'))], check=True)
    shutil.copytree(BEISPIELE / 'example-skill-plugin' / 'skills', quelle(ordner, 'merkblatt') / 'skills')
    liste_pfad(ordner).parent.mkdir(parents=True)
    liste_schreiben(ordner, {
        'format': 1,
        'plugins': [
            {'shortName': name, 'repository': f'testmarkt/{name}', 'audiences': gruppen}
            for name, (_, gruppen) in PLUGINS.items()
        ],
    })
    for name in PLUGINS:
        release(ordner, name, '1.0.0', rechte=False)


def liste_schreiben(ordner: Path, liste: dict) -> None:
    liste_pfad(ordner).write_text(json.dumps(liste, ensure_ascii=False, indent=2), 'utf-8')


def vermerk(ordner: Path, name: str, befehl: str, versionen: list) -> None:
    liste = json.loads(liste_pfad(ordner).read_text('utf-8'))
    eintrag = next(e for e in liste['plugins'] if e['shortName'] == name)
    eintrag.pop('recalls', None)
    eintrag.pop('discontinued', None)
    if befehl == 'rueckruf':
        eintrag['recalls'] = [{'reason': GRUND, **({'versions': versionen} if versionen else {})}]
    elif befehl == 'eingestellt':
        eintrag['discontinued'] = {'reason': GRUND}
    liste_schreiben(ordner, liste)


def main(argumente: list) -> None:
    if len(argumente) < 2:
        sys.exit(__doc__)
    ordner, befehl, rest = Path(argumente[0]).resolve(), argumente[1], argumente[2:]
    if befehl == 'neu':
        neu(ordner)
        print(f'MOOCP_TEST_GITHUB={ordner / "github"}')
        return
    if not rest or rest[0] not in PLUGINS:
        sys.exit(__doc__)
    if befehl == 'version' and len(rest) >= 2:
        release(ordner, rest[0], rest[1], rechte='--rechte' in rest[2:])
    elif befehl in ('rueckruf', 'eingestellt', 'normal'):
        vermerk(ordner, rest[0], befehl, rest[1:])
    else:
        sys.exit(__doc__)


if __name__ == '__main__':
    main(sys.argv[1:])
