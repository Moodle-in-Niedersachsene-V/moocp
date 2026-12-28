#!/usr/bin/env python3
"""An invented marketplace in a folder, to walk through updates, recalls and
"discontinued" (docs/agents/testing.md). The app reads it instead of GitHub
with MOOCP_TEST_GITHUB=<folder>/github (lib/update/test_source.dart).

  python3 tool/test_marketplace.py <folder> new
  python3 tool/test_marketplace.py <folder> version <plugin> <version> [--rights]
  python3 tool/test_marketplace.py <folder> recall <plugin> [version ...]
  python3 tool/test_marketplace.py <folder> discontinue <plugin>
  python3 tool/test_marketplace.py <folder> restore <plugin>

The plugins are the two examples of the repository: `beispiel` (with a program,
`new` compiles it with dart) and `merkblatt` (a skill only). The archives of
every version are also kept in <folder>/files, for "Plugin aus Datei
installieren".
"""

import hashlib
import json
import os
import platform
import shutil
import subprocess
import sys
import zipfile
from pathlib import Path

EXAMPLES = Path(__file__).resolve().parent.parent / 'example'
PLUGINS = {
    'beispiel': ('example-plugin', ['BBS']),
    'merkblatt': ('example-skill-plugin', ['Grundschule']),
}
REASON = 'Erfundener Grund zum Testen.'
# The additional address that `--rights` adds; the page does not exist.
NEW_RIGHT = {'pattern': '/mod/beispiel/neu.php', 'access': 'lesen', 'reason': 'Erfunden, zum Testen der neuen Zustimmung.'}


def source(folder: Path, name: str) -> Path:
    """The plugin folder the archives are built from."""
    return folder / 'build' / name


def list_path(folder: Path) -> Path:
    return folder / 'github' / 'Moodle-in-Niedersachsene-V' / 'moocp-plugins' / 'moocp-plugins.json'


def archive_name(name: str, description: dict) -> str:
    version = description['version']
    if 'program' not in description:
        return f'{name}_{version}.moocp'
    system = {'darwin': 'macos', 'win32': 'windows'}.get(sys.platform, 'linux')
    arch = 'arm64' if platform.machine() in ('arm64', 'aarch64') else 'x64'
    return f'{name}_{system}_{arch}_{version}.moocp'


def release(folder: Path, name: str, version: str, rights: bool) -> None:
    build = source(folder, name)
    description = json.loads((EXAMPLES / PLUGINS[name][0] / 'plugin.json').read_text('utf-8'))
    description['version'] = version
    if rights:
        if 'program' not in description:
            sys.exit('--rights needs a plugin with a program.')
        description['additionalAddresses'].append(NEW_RIGHT)
    text = json.dumps(description, ensure_ascii=False, indent=2)
    (build / 'plugin.json').write_text(text, 'utf-8')

    files = folder / 'files'
    files.mkdir(exist_ok=True)
    archive = files / archive_name(name, description)
    with zipfile.ZipFile(archive, 'w', zipfile.ZIP_DEFLATED) as z:
        for file in sorted(build.rglob('*')):
            z.write(file, file.relative_to(build))
    checksum = f'{hashlib.sha256(archive.read_bytes()).hexdigest()}  {archive.name}\n'
    # As bytes: the app reads the file with LF, also on Windows.
    Path(f'{archive}.sha256').write_bytes(checksum.encode('utf-8'))

    # The folder of the repository shows the latest release only.
    target = folder / 'github' / 'testmarkt' / name
    shutil.rmtree(target, ignore_errors=True)
    target.mkdir(parents=True)
    shutil.copy(archive, target)
    shutil.copy(f'{archive}.sha256', target)
    (target / 'plugin.json').write_text(text, 'utf-8')


def build_command(target: Path) -> list:
    """The script that compiles the example plugin; dart from DART, else the search path."""
    script = EXAMPLES / 'example-plugin'
    if sys.platform != 'win32':
        return ['bash', str(script / 'bauen.sh'), str(target)]
    command = ['powershell', '-ExecutionPolicy', 'Bypass', '-File', str(script / 'bauen.ps1'), '-Ziel', str(target)]
    return command + (['-Dart', os.environ['DART']] if os.environ.get('DART') else [])


def new(folder: Path) -> None:
    if folder.exists() and any(folder.iterdir()) and not list_path(folder).exists():
        sys.exit(f'{folder} is neither empty nor a test marketplace.')
    for part in ('build', 'github', 'files'):
        shutil.rmtree(folder / part, ignore_errors=True)
    subprocess.run(build_command(source(folder, 'beispiel')), check=True)
    shutil.copytree(EXAMPLES / 'example-skill-plugin' / 'skills', source(folder, 'merkblatt') / 'skills')
    list_path(folder).parent.mkdir(parents=True)
    write_list(folder, {
        'format': 1,
        'plugins': [
            {'shortName': name, 'repository': f'testmarkt/{name}', 'audiences': audiences}
            for name, (_, audiences) in PLUGINS.items()
        ],
    })
    for name in PLUGINS:
        release(folder, name, '1.0.0', rights=False)


def write_list(folder: Path, listing: dict) -> None:
    list_path(folder).write_text(json.dumps(listing, ensure_ascii=False, indent=2), 'utf-8')


def mark(folder: Path, name: str, command: str, versions: list) -> None:
    listing = json.loads(list_path(folder).read_text('utf-8'))
    entry = next(e for e in listing['plugins'] if e['shortName'] == name)
    entry.pop('recalls', None)
    entry.pop('discontinued', None)
    if command == 'recall':
        entry['recalls'] = [{'reason': REASON, **({'versions': versions} if versions else {})}]
    elif command == 'discontinue':
        entry['discontinued'] = {'reason': REASON}
    write_list(folder, listing)


def main(arguments: list) -> None:
    if len(arguments) < 2:
        sys.exit(__doc__)
    folder, command, rest = Path(arguments[0]).resolve(), arguments[1], arguments[2:]
    if command == 'new':
        new(folder)
        print(f'MOOCP_TEST_GITHUB={folder / "github"}')
        return
    if not rest or rest[0] not in PLUGINS:
        sys.exit(__doc__)
    if command == 'version' and len(rest) >= 2:
        release(folder, rest[0], rest[1], rights='--rights' in rest[2:])
    elif command in ('recall', 'discontinue', 'restore'):
        mark(folder, rest[0], command, rest[1:])
    else:
        sys.exit(__doc__)


if __name__ == '__main__':
    main(sys.argv[1:])
