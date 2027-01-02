#!/usr/bin/env python3
"""Opens one issue per year that lists the official sources of the school type skills (#916, E53).

    python tool/ci_quellenpruefung.py text                       print the issue text
    python tool/ci_quellenpruefung.py create --repo owner/name   open the issue unless it exists

The sources come from skills/*-niedersachsen/references/quellen.md, one line each:
    - [Title](URL) · Stand: 18.08.2026 · geprüft: 02.01.2027
"""
import argparse
import datetime
import json
import pathlib
import re
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
# A URL may contain one level of parentheses; the official file names do.
LINE = re.compile(r'^- \[(?P<title>.+?)\]\((?P<url>https://(?:[^\s()]|\([^\s()]*\))+)\) · Stand: (?P<version>.+?) · geprüft: (?P<checked>\d{2}\.\d{2}\.\d{4})$')


def title(year):
    return f'Amtliche Vorgaben der Schulformen prüfen ({year})'


def read_sources(root):
    """Returns {skill: [match, ...]}; a malformed line is an error, not a silent gap."""
    result = {}
    for path in sorted((root / 'skills').glob('*-*/references/quellen.md')):
        entries = []
        for number, line in enumerate(path.read_text(encoding='utf-8').splitlines(), 1):
            if not line.startswith('- ['):
                continue
            match = LINE.match(line.rstrip())
            if not match:
                raise ValueError(f'{path.relative_to(root).as_posix()}:{number}: unexpected format')
            entries.append(match)
        if not entries:
            raise ValueError(f'{path.relative_to(root).as_posix()}: no sources')
        result[path.parent.parent.name] = entries
    if not result:
        raise ValueError('no quellen.md found')
    return result


def issue_text(sources):
    lines = [
        'Einmal im Jahr, zum Beginn des Schuljahres, wird geprüft, ob die Skills der Schulformen noch zu den '
        'amtlichen Vorgaben passen (E53). Dieses Issue hat ein Workflow angelegt.',
        '',
        'Je Quelle: Gibt es eine neue Fassung? Wenn ja, den Skill anpassen und in seiner `references/quellen.md` '
        'Adresse und „Stand“ ändern. In jedem Fall das Datum hinter „geprüft“ erneuern.',
        '',
        'Außerdem: Gibt es Rückmeldungen von Lehrkräften dieser Schulformen, die noch nicht eingearbeitet sind?',
    ]
    for skill, entries in sources.items():
        lines += ['', f'## `{skill}`', '']
        lines += [f'- [ ] [{m["title"]}]({m["url"]}) – Stand {m["version"]}, geprüft {m["checked"]}' for m in entries]
    return '\n'.join(lines) + '\n'


def gh(*args):
    return subprocess.run(['gh', *args], check=True, capture_output=True, text=True, encoding='utf-8').stdout


def create(repo, year, text, run=gh):
    """Opens the issue; a second run in the same year changes nothing."""
    wanted = title(year)
    found = json.loads(run('issue', 'list', '-R', repo, '--state', 'all', '--search', f'"{wanted}" in:title',
                           '--json', 'title,url'))
    for issue in found:
        if issue['title'] == wanted:
            return f'exists: {issue["url"]}'
    with tempfile.TemporaryDirectory() as folder:
        body = pathlib.Path(folder) / 'body.md'
        body.write_text(text, encoding='utf-8')
        return run('issue', 'create', '-R', repo, '--title', wanted, '--body-file', str(body),
                   '--label', 'skills', '--label', 'ready-for-human').strip()


def main():
    sys.stdout.reconfigure(encoding='utf-8')
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(dest='command', required=True)
    commands.add_parser('text')
    commands.add_parser('create').add_argument('--repo', required=True)
    args = parser.parse_args()
    text = issue_text(read_sources(ROOT))
    print(text if args.command == 'text' else create(args.repo, datetime.date.today().year, text))


if __name__ == '__main__':
    main()
