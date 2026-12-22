#!/usr/bin/env python3
"""Entscheidungen des Release-Workflows (.github/workflows/release.yml, E39).

Das Skript läuft nur auf GitHub-Runnern und in den Tests der Maintainer; die
App braucht es nicht. Die YAML-Datei ruft es nur auf:

  plan           Soll gebaut und veröffentlicht werden, mit welcher Version
                 und welchem Tag? Schreibt das Ergebnis nach $GITHUB_OUTPUT.
  check-source   Prüft die Basisversion im ausgewählten Quellstand.
  set-version    Setzt die Version in pubspec.yaml der Arbeitskopie (die
                 Nightly-Version kommt so in den Bau, ohne Commit).
  notes          Schreibt den Abschnitt der Version aus CHANGELOG.md.
  check-assets   Prüft, dass ein Bau die erwarteten Pakete geliefert hat.
  publish        Legt Tag und Release an und hängt die Pakete an.
  bump-pr        Legt nach stabiler Freigabe den Zweig für die nächste Nebenversion an
                 und öffnet ein Issue, damit ein Maintainer den PR selbst öffnet.
  core-label     Setzt an einem PR mit Kern-Dateien das Label `kern` (Checks).

Veröffentlicht wird nur aus dem offiziellen Repository: eine Nightly aus
`main`, eine stabile Nebenversion regulär aus einer veröffentlichten Nightly
oder als begründete gemeinsame Ausnahme aus einem geprüften main-SHA.
Hotfixes verwenden weiter einen Tag `v<Version>` auf der Release-Linie. Jeder andere Lauf
(Zweig, Fork, `publish: false`) baut nur und lädt die Pakete als Artefakte
hoch; er legt weder Tag noch Release an.
"""
import argparse
import base64
from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import re
import subprocess
import sys

OFFICIAL_REPO = 'Moodle-in-Niedersachsene-V/moocp'
PLATFORMS = ('linux', 'windows', 'macos')
# Die Labels der Gruppe „Release“ aus CONTRIBUTING.md.
LABELS = {
    'nightly': ('fbca04', 'Found in or about a nightly'),
    'post-reviewed': ('0e8a16', 'PR reviewed after its merge'),
    'kern': ('d93f0b', 'Touches core files; post-review is informational'),
}
# Die Liste der Kern-Dateien (CONTRIBUTING.md, „Review and merge“).
CODEOWNERS = '.github/CODEOWNERS'
NIGHTLY_TAG = re.compile(r'^v(\d+\.\d+\.\d+)-nightly\.(\d{8})\.(\d+)$')
STABLE_TAG = re.compile(r'^v(\d+\.\d+\.\d+)$')


class CommandError(Exception):
    """Ein Befehl ist gescheitert; `stderr` trägt seine Fehlermeldung."""

    def __init__(self, args, returncode, stderr):
        super().__init__(f'{" ".join(args[:3])} …: Exit {returncode}: {stderr.strip()}')
        self.returncode = returncode
        self.stderr = stderr


class ReleaseError(Exception):
    """Der Lauf darf so nicht weiter; die Meldung nennt den Grund."""


def run(*args):
    """Führt einen Befehl aus und gibt seine Ausgabe zurück (in Tests ersetzt)."""
    result = subprocess.run(args, capture_output=True, text=True, encoding='utf-8')
    if result.returncode != 0:
        raise CommandError(args, result.returncode, result.stderr)
    return result.stdout


def api(path):
    """Fragt die GitHub-API; ein 404 ergibt None, jeder andere Fehler bricht ab."""
    try:
        return json.loads(run('gh', 'api', path) or 'null')
    except CommandError as error:
        if 'HTTP 404' in error.stderr:
            return None
        raise


def api_pages(path):
    """Liest jede Seite einer GitHub-Liste; unvollständige Antworten brechen ab."""
    page = 1
    while True:
        rows = api(f'{path}&per_page=100&page={page}')
        if not isinstance(rows, list):
            raise ReleaseError(f'GitHub-Liste konnte nicht gelesen werden: {path}')
        yield from rows
        if len(rows) < 100:
            return
        page += 1


def nightly_bugs(repo, tag=None):
    """Block affected/unknown nightlies; direct stable blocks every open nightly bug."""
    match = NIGHTLY_TAG.fullmatch(tag) if tag else None
    candidate = tuple(map(int, (*match.group(1).split('.'), match.group(2), match.group(3)))) if match else None
    blockers = []
    for issue in api_pages(f'repos/{repo}/issues?state=open&labels=nightly,bug'):
        if 'pull_request' in issue:
            continue
        # Sowohl Tag als auch die numerische Anzeige der App sind zulässig.
        versions = re.findall(r'(?<![\d.])(\d+)\.(\d+)\.(\d+)(?:-nightly\.|\.)(\d{8})\.(\d+)(?![\d.])',
                              issue.get('body') or '')
        if candidate is None or not versions or any(tuple(map(int, version)) <= candidate for version in versions):
            blockers.append(f'#{issue["number"]}')
    return blockers


def is_ancestor(repo, base, head):
    """Prüft die Erreichbarkeit, statt PR-Datum und Commit-Datum zu verwechseln."""
    if base == head:
        return True
    comparison = api(f'repos/{repo}/compare/{base}...{head}?per_page=1') or {}
    status = comparison.get('status')
    if status not in ('identical', 'ahead', 'behind', 'diverged'):
        raise ReleaseError(f'Abstammung von {base} zu {head} konnte nicht geprüft werden.')
    return status in ('identical', 'ahead')


# --- Kern-PRs als Review-Hinweis -----------------------------------------------

def core_patterns(codeowners):
    """Die Muster der Kern-Dateien aus .github/CODEOWNERS (CONTRIBUTING „Review and merge“).

    Eine fehlende oder unlesbare Liste meldet der aufrufende Prüflauf bzw.
    Projektbericht als Fehler.
    """
    try:
        text = Path(codeowners).read_text(encoding='utf-8')
    except OSError as error:
        raise ReleaseError(f'{codeowners} fehlt: Kern-Dateien können nicht bestimmt werden.') from error
    patterns = [line.split()[0] for line in text.splitlines()
                if line.strip() and not line.lstrip().startswith('#')]
    if not patterns:
        raise ReleaseError(f'{codeowners} nennt keine Kern-Dateien.')
    # GitHub läse ein Muster ohne „/“ am Anfang oder mit „**“ anders als is_core;
    # falsche Zuordnungen würden den Review-Hinweis verfälschen.
    odd = [pattern for pattern in patterns if not pattern.startswith('/') or '**' in pattern]
    if odd:
        raise ReleaseError(f'{codeowners}: Muster, die die Kern-Zuordnung nicht versteht: {", ".join(odd)}')
    return patterns


def is_core(path, patterns):
    """Ob ein Pfad unter ein Muster fällt; CODEOWNERS nutzt hier nur Datei, Ordner/ und *."""
    for pattern in patterns:
        pattern = pattern.lstrip('/')
        if pattern.endswith('/'):
            if path.startswith(pattern):
                return True
        elif re.fullmatch('[^/]*'.join(map(re.escape, pattern.split('*'))), path):
            return True
    return False


def touches_core(repo, number, patterns):
    """Ob ein PR eine Kern-Datei ändert, auch beim Umbenennen weg von ihr."""
    for changed in api_pages(f'repos/{repo}/pulls/{number}/files?'):
        paths = [changed.get('filename'), changed.get('previous_filename')]
        if any(path and is_core(path, patterns) for path in paths):
            return True
    return False


def unreviewed_core_prs(repo, sha, codeowners):
    """Offene Nachprüfungen im gewählten Stand, nur als Information im Projektbericht.

    Auch bereits veröffentlichte Kern-PRs bleiben sichtbar, bis sie geprüft sind.
    """
    patterns = core_patterns(codeowners)
    # Der Projektbericht hat einen vollständigen Checkout. Ein lokaler Durchlauf
    # vermeidet eine Compare-API-Anfrage je historischem, ungeprüftem PR.
    reachable = set(run('git', 'rev-list', sha).splitlines())
    missing = []
    for pr in api_pages(f'repos/{repo}/pulls?state=closed'):
        if not pr.get('merged_at') or any(label['name'] == 'post-reviewed' for label in pr.get('labels', [])):
            continue
        merge_sha = pr.get('merge_commit_sha')
        if not merge_sha:
            raise ReleaseError(f'Der Merge-Commit von PR #{pr["number"]} fehlt.')
        if merge_sha not in reachable:
            continue
        if touches_core(repo, pr['number'], patterns):
            missing.append(f'#{pr["number"]}')
    return missing


def core_label(repo, number, codeowners=CODEOWNERS):
    """Setzt `kern`, wenn der PR Kern-Dateien ändert; nur zur Übersicht."""
    if not touches_core(repo, number, core_patterns(codeowners)):
        return False
    ensure_labels(repo)
    run('gh', 'api', '--method', 'POST', f'repos/{repo}/issues/{number}/labels', '-f', 'labels[]=kern')
    return True


def today():
    """Das Datum des Laufs in UTC: JJJJMMTT."""
    return datetime.now(timezone.utc).strftime('%Y%m%d')


# --- Version -----------------------------------------------------------------

def read_pubspec_version(pubspec='pubspec.yaml'):
    """Die Version aus pubspec.yaml ohne Buildnummer, etwa 0.13.0.

    `main` führt immer eine Version ohne Vorabkennung (E39): Die Nightly setzt
    sie erst beim Bau dazu, nie im Quelltext.
    """
    return parse_pubspec_version(Path(pubspec).read_text(encoding='utf-8'))


def parse_pubspec_version(text):
    """Liest dieselbe Versionsform aus einer Arbeitskopie oder einem Git-Blob."""
    found = re.search(r'^version:\s*(\S+)\s*$', text, re.MULTILINE)
    if not found:
        raise ReleaseError('Keine Version in pubspec.yaml gefunden.')
    match = re.fullmatch(r'(\d+\.\d+\.\d+)(?:\+\d+)?', found.group(1))
    if not match:
        raise ReleaseError(f'Die Version in pubspec.yaml ({found.group(1)}) hat nicht die Form x.y.z oder x.y.z+n.')
    return match.group(1)


def set_pubspec_version(version, build, pubspec='pubspec.yaml'):
    """Schreibt `version: <version>+<build>` in pubspec.yaml, sonst nichts.

    Gebaut wird aus der Arbeitskopie des Runners; nichts davon wird
    committet. Zeilenenden und alle anderen Zeilen bleiben unverändert.
    """
    path = Path(pubspec)
    text = path.read_bytes().decode('utf-8')
    new, count = re.subn(r'^version:[^\r\n]*', f'version: {version}+{build}', text, count=1, flags=re.MULTILINE)
    if count != 1:
        raise ReleaseError('Keine Version in pubspec.yaml gefunden.')
    path.write_bytes(new.encode('utf-8'))


def next_nightly_number(repo, base, date):
    """Die laufende Nummer der nächsten Nightly dieses Tages: 1, 2, …

    Gezählt wird nach den Tags, nicht nach den Releases: Ein Tag ohne Release
    (ein halb gescheiterter Lauf) darf seine Nummer nicht noch einmal bekommen.
    """
    prefix = f'v{base}-nightly.{date}.'
    refs = api(f'repos/{repo}/git/matching-refs/tags/{prefix}') or []
    numbers = []
    for ref in refs:
        found = NIGHTLY_TAG.match(ref['ref'].removeprefix('refs/tags/'))
        if found and found.group(1) == base and found.group(2) == date:
            numbers.append(int(found.group(3)))
    return max(numbers, default=0) + 1


# Die Namen der Aufträge im Workflow Checks, zugleich die erforderlichen Prüfungen von main.
REQUIRED_CHECKS = ('flutter analyze', 'flutter test')


def failed_checks(repo, sha):
    """Welche der erforderlichen Prüfungen auf dem Commit nicht grün sind (leer = alle grün).

    Je Name zählt der jüngste Lauf: ein wiederholter grüner Lauf hebt ein früheres Rot auf.
    """
    runs = (api(f'repos/{repo}/commits/{sha}/check-runs?per_page=100') or {}).get('check_runs', [])
    latest = {}
    for check in runs:
        name = check.get('name')
        if name in REQUIRED_CHECKS and (name not in latest or check.get('id', 0) > latest[name].get('id', 0)):
            latest[name] = check
    return [name for name in REQUIRED_CHECKS
            if latest.get(name, {}).get('conclusion') != 'success']


def is_on_release_line(repo, sha, version):
    """Ob der Commit auf dem zur Tag-Version passenden Zweig release/x.y liegt."""
    major, minor, _ = version.split('.')
    branch = f'release/{major}.{minor}'
    refs = api(f'repos/{repo}/git/matching-refs/heads/{branch}') or []
    if not any(ref['ref'] == f'refs/heads/{branch}' for ref in refs):
        return False
    return is_ancestor(repo, sha, branch)


# --- Plan --------------------------------------------------------------------

def plan(env, today_value=None, pubspec='pubspec.yaml'):
    """Entscheidet über den Lauf; gibt ein Wörterbuch für $GITHUB_OUTPUT zurück.

    `env`: event, ref, sha, repo, channel ('nightly' oder 'stable'),
    publish (bool, ob der Aufrufer veröffentlichen will).
    """
    event = env['event']
    ref = env['ref']
    repo = env['repo']
    sha = env['sha']
    manual = event == 'workflow_dispatch'
    pushed_tag = event == 'push' and ref.startswith('refs/tags/')
    channel = 'stable' if pushed_tag else (env.get('channel') or 'nightly')
    if channel not in ('nightly', 'stable'):
        raise ReleaseError(f'Unbekannter Kanal: {channel}')
    # Nightlies nur von Hand, Hotfixes auch durch einen bewusst gepushten Tag.
    # Einen Zeitplan gibt es nicht (E39).
    gate_only = env.get('gate_only', False)
    wants_publish = (manual or pushed_tag) and env.get('publish', True) and not gate_only
    base = read_pubspec_version(pubspec)

    # Wer veröffentlichen darf, steht hier und nirgends sonst: nur das
    # offizielle Repository, eine Nightly nur von `main`, eine stabile Version
    # aus einer Nightly; Hotfixes behalten den bestehenden Tag-Pfad.
    official = repo == OFFICIAL_REPO
    on_main = ref == 'refs/heads/main'
    tag_ref = ref.removeprefix('refs/tags/') if ref.startswith('refs/tags/') else ''
    nightly_tag = env.get('nightly_tag', '')
    exception = env.get('stable_exception', False)
    exception_reason = env.get('exception_reason', '').strip()
    stable_sha = env.get('stable_sha', '')
    if exception or exception_reason or stable_sha:
        if not (exception and exception_reason and re.fullmatch(r'[0-9a-f]{40}', stable_sha)):
            raise ReleaseError('Stable-Ausnahme braucht Schalter, Begründung und vollständigen SHA (40 Hexzeichen).')
        if '\n' in exception_reason or '\r' in exception_reason:
            raise ReleaseError('Die Begründung muss in einer Zeile stehen.')
        if not manual or not on_main or channel != 'stable' or nightly_tag or not official:
            raise ReleaseError('Stable-Ausnahme nur manuell auf main im offiziellen Repository, ohne Nightly-Tag.')
    if gate_only and (channel != 'stable' or not (nightly_tag or exception)):
        raise ReleaseError('Nur die Schranke prüfen braucht stable und einen Nightly-Tag oder die vollständige Ausnahme.')
    if nightly_tag and channel != 'stable':
        raise ReleaseError('--nightly-tag gehört zum Kanal stable.')
    reason = ''
    if not wants_publish:
        reason = 'kein Veröffentlichen verlangt'
    elif not official:
        reason = 'nicht das offizielle Repository'
    elif channel == 'stable' and nightly_tag and not on_main:
        reason = 'stabile Freigabe nur von main'
    elif channel == 'nightly' and not on_main:
        reason = 'Nightly nur von main'
    elif channel == 'stable' and not tag_ref and not nightly_tag and not exception:
        if manual:
            raise ReleaseError('Eine stabile Version braucht einen Nightly-Tag (--nightly-tag) oder die begründete Stable-Ausnahme; nur Hotfixes verwenden einen fertigen Tag v<Version>.')
        reason = 'stabile Version nur von einem Tag'
    publish = wants_publish and not reason

    result = {
        'channel': channel, 'build': 'false' if gate_only else 'true', 'publish': 'false', 'prerelease': 'false',
        'base_version': base, 'version': base, 'tag': f'v{base}', 'build_number': '',
        'version_suffix': '', 'reason': reason, 'sha': sha, 'nightly_tag': nightly_tag,
        'stable_exception': 'true' if exception else 'false', 'exception_reason': exception_reason,
    }

    if channel == 'nightly':
        # Stabil wird nur eine Nightly der Form x.y.0 (unten). Eine Fehlerversion
        # auf main ergäbe Nightlies, aus denen nie eine stabile Version wird.
        if publish and base.split('.')[-1] != '0':
            raise ReleaseError(f'pubspec.yaml trägt {base}: Eine Nightly braucht die kommende Nebenversion (x.y.0).')
        date = today_value or today()
        number = next_nightly_number(repo, base, date)
        suffix = f'-nightly.{date}.{number}'
        result.update(version=f'{base}{suffix}', tag=f'v{base}{suffix}', build_number=str(number),
                      version_suffix=suffix, prerelease='true')
    elif exception:
        sha = stable_sha
        if not is_ancestor(repo, sha, 'main'):
            raise ReleaseError('Der Ausnahme-SHA liegt nicht auf main.')
        # Merge ancestry also includes PR heads that were never the main tree.
        runs = api(f'repos/{repo}/actions/runs?head_sha={sha}&branch=main&event=push&per_page=1') or {}
        if not runs.get('total_count'):
            raise ReleaseError('Der Ausnahme-SHA war nie ein gepushter Stand von main.')
        source = api(f'repos/{repo}/contents/pubspec.yaml?ref={sha}') or {}
        base = parse_pubspec_version(base64.b64decode(source.get('content', '')).decode('utf-8'))
        if base.split('.')[-1] != '0':
            raise ReleaseError('Stable-Ausnahme braucht eine Nebenversion (x.y.0).')
        result.update(sha=sha, base_version=base, version=base, tag=f'v{base}')
        bugs = nightly_bugs(repo)
        if bugs:
            raise ReleaseError('Offene Nightly-Fehler sperren die Ausnahme: ' + ', '.join(bugs))
    elif nightly_tag:
        found = NIGHTLY_TAG.fullmatch(nightly_tag)
        if not found:
            raise ReleaseError('Eine stabile Version braucht den Tag einer Nightly.')
        release = api(f'repos/{repo}/releases/tags/{nightly_tag}')
        if not release or release.get('draft') or not release.get('prerelease'):
            raise ReleaseError(f'{nightly_tag} ist keine veröffentlichte Nightly.')
        commit = api(f'repos/{repo}/commits/{nightly_tag}') or {}
        sha = commit.get('sha', '')
        if not re.fullmatch(r'[0-9a-f]{40}', sha):
            raise ReleaseError(f'Der Commit von {nightly_tag} fehlt.')
        # gh release create --target übergibt den gebauten SHA unverändert als
        # target_commitish. Nur dieser gespeicherte Voll-SHA bindet das Alter
        # an den veröffentlichten Stand; Zweignamen/kurze SHAs sind mehrdeutig.
        # Release-Metadaten bleiben durch Berechtigte änderbar, sind also kein
        # kryptografischer Nachweis gegen manipulierte Veröffentlichungen.
        published_sha = release.get('target_commitish')
        if not isinstance(published_sha, str) or not re.fullmatch(r'[0-9a-f]{40}', published_sha):
            raise ReleaseError(f'Der Veröffentlichungscommit von {nightly_tag} fehlt oder ist nicht eindeutig (target_commitish braucht den Voll-SHA).')
        if sha != published_sha:
            raise ReleaseError(f'Der Commit von {nightly_tag} passt nicht zur Veröffentlichung.')
        base = found.group(1)
        if base.split('.')[-1] != '0':
            raise ReleaseError('Eine Nightly muss eine kommende Nebenversion tragen (x.y.0).')
        result.update(sha=sha, base_version=base, version=base, tag=f'v{base}')
        # Auch der Freigabe-Probelauf prüft die Schranke; der reine Paketbau
        # ohne Nightly-Auswahl bleibt davon unabhängig.
        try:
            published = datetime.fromisoformat(release['published_at'].replace('Z', '+00:00'))
            now = (datetime.strptime(today_value, '%Y%m%d').replace(tzinfo=timezone.utc)
                   if today_value else datetime.now(timezone.utc))
            old_enough = now - published >= timedelta(days=14)
        except (KeyError, ValueError, TypeError):
            raise ReleaseError(f'Veröffentlichungsdatum von {nightly_tag} fehlt oder ist ungültig.')
        if not old_enough:
            raise ReleaseError(f'{nightly_tag} ist noch keine 14 Tage veröffentlicht.')
        if not is_ancestor(repo, sha, 'main'):
            raise ReleaseError(f'{nightly_tag} liegt nicht auf main.')
        bugs = nightly_bugs(repo, nightly_tag)
        if bugs:
            raise ReleaseError('Offene Nightly-Fehler (betroffen oder Version unbekannt): ' + ', '.join(bugs))
    elif publish or (official and STABLE_TAG.fullmatch(tag_ref)):
        found = STABLE_TAG.fullmatch(tag_ref)
        if not found:
            raise ReleaseError(f'Der Tag {tag_ref} hat nicht die Form v<Version> (x.y.z).')
        if found.group(1).split('.')[-1] == '0':
            raise ReleaseError('Eine stabile Nebenversion braucht eine gewählte veröffentlichte Nightly (--nightly-tag).')
        if found.group(1) != base:
            raise ReleaseError(f'Der Tag {tag_ref} passt nicht zur Version {base} in pubspec.yaml auf diesem Stand.')
        if not is_on_release_line(repo, sha, base):
            raise ReleaseError(f"Der Tag {tag_ref} liegt nicht auf release/{'.'.join(base.split('.')[:2])}.")
        commit = api(f'repos/{repo}/commits/{tag_ref}') or {}
        if commit.get('sha') != sha:
            raise ReleaseError(f'Der Tag {tag_ref} zeigt nicht auf den gebauten Commit {sha}.')
        result['tag'] = tag_ref

    if exception or (channel == 'stable' and not nightly_tag and (publish or (official and STABLE_TAG.fullmatch(tag_ref)))):
        latest = api(f'repos/{repo}/releases/latest')
        latest_tag = latest.get('tag_name') if isinstance(latest, dict) else None
        latest_version = STABLE_TAG.fullmatch(latest_tag) if isinstance(latest_tag, str) else None
        if (not latest_version or latest.get('draft') is not False or latest.get('prerelease') is not False):
            raise ReleaseError('Die aktuelle stabile Version konnte nicht verlässlich ermittelt werden.')
        if tuple(map(int, base.split('.'))) <= tuple(map(int, latest_version.group(1).split('.'))):
            raise ReleaseError(f'Die Version {base} muss neuer als die aktuelle stabile Version {latest_tag} sein.')

    if channel == 'stable' and (nightly_tag or exception):
        environment = api(f'repos/{repo}/environments/stable') or {}
        approvals = [rule for rule in environment.get('protection_rules', [])
                     if rule.get('type') == 'required_reviewers']
        if not any(rule.get('prevent_self_review') and rule.get('reviewers') for rule in approvals):
            raise ReleaseError('Environment stable braucht Pflicht-Reviewer und ausgeschlossene Selbstfreigabe.')

    if publish or (channel == 'stable' and (nightly_tag or exception)):
        # Veröffentlicht wird nur, was Checks geprüft hat: Der Release-Workflow selbst
        # prüft und testet nicht noch einmal (E39, Datenschutz in jeder Nightly).
        failed = failed_checks(repo, sha)
        if failed:
            raise ReleaseError(f'Auf {sha[:12]} sind die Prüfungen nicht grün: {", ".join(failed)}. '
                               'Erst Checks abwarten oder neu starten.')
        if api(f'repos/{repo}/releases/tags/{result["tag"]}') is not None:
            raise ReleaseError(f'Zum Tag {result["tag"]} gibt es schon ein Release.')
        result['publish'] = 'true' if publish else 'false'
    return result


# --- Pakete, Text, Veröffentlichen --------------------------------------------

def expected_files(version, platform=None):
    """Die Namen der Pakete, wie die Update-Prüfung der App sie sucht (E19, E24)."""
    files = {
        'windows': [f'moocp_setup_{version}.exe'],
        'linux': [f'moocp_setup_{version}.run', f'moocp_{version}-x86_64.AppImage', f'moocp_{version}_amd64.deb'],
        'macos': [f'moocp_{version}_macos.dmg'],
    }
    if platform:
        return files[platform]
    return [name for p in ('windows', 'linux', 'macos') for name in files[p]]


def check_assets(directory, version, platform=None):
    """Prüft, dass jedes erwartete Paket da und nicht leer ist; gibt fehlende Namen zurück."""
    problems = []
    for name in expected_files(version, platform):
        path = Path(directory) / name
        if not path.is_file():
            problems.append(f'{name}: fehlt')
        elif path.stat().st_size == 0:
            problems.append(f'{name}: leer')
    return problems


def _version_heading(base):
    return re.compile(rf'^##\s+v?{re.escape(base)}(\s|$)')


def has_changelog_heading(base, changelog='CHANGELOG.md'):
    """Ob CHANGELOG.md die Überschrift `## <Version>` hat, auch über einem leeren Abschnitt."""
    heading = _version_heading(base)
    return any(heading.match(line) for line in Path(changelog).read_text(encoding='utf-8').splitlines())


def changelog_section(base, changelog='CHANGELOG.md'):
    """Der Abschnitt `## <Version>` aus CHANGELOG.md ohne Überschrift; None, wenn er fehlt oder leer ist."""
    lines = Path(changelog).read_text(encoding='utf-8').splitlines()
    heading = _version_heading(base)
    for index, line in enumerate(lines):
        if heading.match(line):
            body = []
            for following in lines[index + 1:]:
                if following.startswith('## '):
                    break
                body.append(following)
            text = '\n'.join(body).strip()
            return text or None
    return None


def ensure_labels(repo):
    """Legt die Labels der Gruppe „Release“ (`nightly`, `post-reviewed`, `kern`) an, wo sie fehlen."""
    existing = {label['name'].lower() for label in json.loads(
        run('gh', 'label', 'list', '--repo', repo, '--limit', '200', '--json', 'name'))}
    created = []
    for name, (color, description) in LABELS.items():
        if name not in existing:
            run('gh', 'label', 'create', name, '--repo', repo, '--color', color, '--description', description)
            created.append(name)
    return created


def publish(repo, sha, channel, tag, version, notes_file, assets_dir, nightly_tag='',
            stable_exception=False, exception_reason=''):
    """Legt Tag und Release an und hängt alle fünf Pakete an.

    Eine Nightly legt ihren Tag selbst an, genau auf dem gebauten Commit
    (`--target`), und ist Vorabversion, nie „latest“; eine stabile Version
    legt ihren Tag nach der erneut geprüften Schranke am gebauten Commit an
    und wird „latest“. Hotfixes nehmen einen vorhandenen Tag.
    """
    problems = check_assets(assets_dir, version)
    if problems:
        raise ReleaseError('Pakete unvollständig: ' + '; '.join(problems))
    if channel == 'stable' and (nightly_tag or stable_exception):
        candidate = plan({'event': 'workflow_dispatch', 'ref': 'refs/heads/main',
                          'repo': repo, 'sha': sha, 'channel': 'stable',
                          'nightly_tag': nightly_tag, 'publish': True,
                          'stable_exception': stable_exception, 'stable_sha': sha if stable_exception else '',
                          'exception_reason': exception_reason})
        if (candidate['sha'], candidate['tag'], candidate['version']) != (sha, tag, version):
            raise ReleaseError('Commit, Tag oder Version weichen vom geprüften Stable-Kandidaten ab.')
        if stable_exception:
            record_exception_approval(repo, sha, exception_reason, notes_file)
        existing = api(f'repos/{repo}/git/ref/tags/{tag}')
        if existing:
            commit = api(f'repos/{repo}/commits/{tag}') or {}
            if commit.get('sha') != sha:
                raise ReleaseError(f'Der Tag {tag} zeigt auf einen anderen Commit.')
        else:
            # Atomare Ref-Erzeugung: Eine gleichzeitig vergebene Nummer darf
            # niemals still auf einem anderen Commit veröffentlicht werden.
            run('gh', 'api', '--method', 'POST', f'repos/{repo}/git/refs',
                '-f', f'ref=refs/tags/{tag}', '-f', f'sha={sha}')
    elif channel == 'stable':
        candidate = plan({'event': 'workflow_dispatch', 'ref': f'refs/tags/{tag}',
                          'repo': repo, 'sha': sha, 'channel': 'stable', 'publish': True})
        if candidate['publish'] != 'true' or candidate['version'] != version:
            raise ReleaseError('Hotfix-Version oder Repository weicht vom geprüften Plan ab.')
    if channel == 'nightly':
        if api(f'repos/{repo}/git/ref/tags/{tag}') is not None:
            raise ReleaseError(f'Der Tag {tag} gibt es schon; ein zweiter Lauf hat die Nummer vergeben.')
        flags = ['--target', sha, '--prerelease', '--latest=false']
    else:
        flags = ['--verify-tag', '--latest=true']
    ensure_labels(repo)
    files = [str(Path(assets_dir) / name) for name in expected_files(version)]
    run('gh', 'release', 'create', tag, *files, '--repo', repo, '--title', f'moocp {version}',
        '--notes-file', str(notes_file), *flags)


def record_exception_approval(repo, sha, reason, notes_file):
    """Record the environment decision before creating a tag or release."""
    run_id = os.environ.get('GITHUB_RUN_ID', '')
    actor = os.environ.get('GITHUB_ACTOR', '')
    if not run_id.isdigit() or not actor:
        raise ReleaseError('Lauf und auslösender Maintainer fehlen für den Freigabenachweis.')
    approvals = api(f'repos/{repo}/actions/runs/{run_id}/approvals') or []
    reviewers = sorted({entry.get('user', {}).get('login', '') for entry in approvals
                        if entry.get('state') == 'approved'
                        and any(item.get('name') == 'stable' for item in entry.get('environments', []))
                        and entry.get('user', {}).get('login') not in ('', actor)})
    if not reviewers:
        raise ReleaseError('Bestätigung des anderen Maintainers im Environment stable fehlt.')
    evidence = (f'\n\n### Gemeinsame Stable-Ausnahme\n\nBegründung: {reason}\n\n'
                f'Commit: `{sha}`\n\nBeantragt: @{actor}; bestätigt (Environment stable): '
                + ', '.join('@' + reviewer for reviewer in reviewers)
                + f'\n\n[Freigabelauf](https://github.com/{repo}/actions/runs/{run_id})\n')
    with Path(notes_file).open('a', encoding='utf-8') as handle:
        handle.write(evidence)
    summary = os.environ.get('GITHUB_STEP_SUMMARY')
    if summary:
        with open(summary, 'a', encoding='utf-8') as handle:
            handle.write(evidence)


def next_minor(version):
    """Nach x.y.z kommt auf main x.(y+1).0."""
    if not STABLE_TAG.fullmatch(f'v{version}'):
        raise ReleaseError(f'Ungültige stabile Version: {version}')
    major, minor, _ = map(int, version.split('.'))
    return f'{major}.{minor + 1}.0'


def open_bump_pr(repo, released):
    """Bereitet main nach der Veröffentlichung auf die nächste Nightly vor.

    Der Workflow darf in diesem Repository keine PRs öffnen (Organisations-
    einstellung). Er schiebt deshalb nur den Zweig und öffnet ein Issue mit dem
    fertigen Link; den PR öffnet ein Maintainer selbst. Das Issue löst die
    Benachrichtigung aus. Gibt die Adresse des Issues zurück.

    Läuft nur in einem frischen Runner-Checkout mit Schreibberechtigung. Der
    aktuelle main bleibt die Basis, damit neuere Arbeit nicht verloren geht.
    """
    if repo != OFFICIAL_REPO:
        raise ReleaseError('Versions-PR nur im offiziellen Repository.')
    upcoming = next_minor(released)
    branch = f'release/bump-{upcoming}'
    # FETCH_HEAD ist der gerade geholte main, unabhängig vom Runner-Checkout
    # und einer eventuell schon vorhandenen lokalen origin/main-Referenz.
    run('git', 'fetch', 'origin', 'main')
    current = parse_pubspec_version(run('git', 'show', 'FETCH_HEAD:pubspec.yaml'))
    if tuple(map(int, current.split('.'))) >= tuple(map(int, upcoming.split('.'))):
        return f'main steht bereits auf {current}; kein Versions-PR nötig.'
    if current != released:
        raise ReleaseError(f'main trägt {current}, erwartet war {released}; Versions-PR bitte klären.')
    title = f'Nach Stable {released}: PR für {upcoming} öffnen'
    existing = json.loads(run('gh', 'issue', 'list', '--repo', repo, '--state', 'open',
                              '--search', f'"{title}" in:title', '--json', 'url,title'))
    existing = [i for i in existing if i['title'] == title]
    if existing:
        return existing[0]['url']
    # Ein Lauf kann nach dem Push, aber vor dem Issue abbrechen. Wiederholen
    # öffnet dann nur das Issue; kein Force-Push, kein zweiter Commit.
    if not run('git', 'ls-remote', '--heads', 'origin', f'refs/heads/{branch}').strip():
        run('git', 'switch', '--create', branch, 'FETCH_HEAD')
        changelog = Path('CHANGELOG.md')
        text = changelog.read_bytes().decode('utf-8')
        first = re.search(r'^## ', text, re.MULTILINE)
        if not first:
            raise ReleaseError('CHANGELOG.md enthält keine Versionsabschnitte.')
        set_pubspec_version(upcoming, 1)
        if not re.search(rf'^## {re.escape(upcoming)}\s*$', text, re.MULTILINE):
            newline = '\r\n' if '\r\n' in text else '\n'
            text = text[:first.start()] + f'## {upcoming}{newline}{newline}' + text[first.start():]
            changelog.write_bytes(text.encode('utf-8'))
        run('git', 'config', 'user.name', 'github-actions[bot]')
        run('git', 'config', 'user.email', '41898282+github-actions[bot]@users.noreply.github.com')
        run('git', 'add', '--', 'pubspec.yaml', 'CHANGELOG.md')
        run('git', 'commit', '-m', f'Prepare {upcoming} nightlies')
        run('git', 'push', 'origin', f'HEAD:{branch}')
    body = (f'Die stabile Version {released} ist veröffentlicht. Der Zweig `{branch}` hebt `main` '
            f'auf {upcoming} und legt einen leeren Changelog-Abschnitt an.\n\n'
            f'**Zu tun:** [PR öffnen](https://github.com/{repo}/compare/main...{branch}?expand=1) '
            f'(Titel „Prepare {upcoming} nightlies“, Kind: Ship), Checks abwarten, mergen. '
            f'Danach dieses Issue schließen.\n\n'
            'Der Workflow darf in diesem Repository keine Pull Requests öffnen; deshalb macht das ein Maintainer.\n')
    create = ['gh', 'issue', 'create', '--repo', repo, '--title', title, '--body', body]
    actor = os.environ.get('GITHUB_ACTOR', '')
    if actor and not actor.endswith('[bot]'):
        create += ['--assignee', actor]
    return run(*create).strip()


# --- Kommandozeile -------------------------------------------------------------

def write_output(values):
    target = os.environ.get('GITHUB_OUTPUT')
    lines = ''.join(f'{key}={value}\n' for key, value in values.items())
    if target:
        with open(target, 'a', encoding='utf-8') as handle:
            handle.write(lines)
    print(lines, end='')


def flag(text):
    return str(text).strip().lower() not in ('false', '0', 'no', 'nein')


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest='command', required=True)

    p = sub.add_parser('plan')
    p.add_argument('--event', default=os.environ.get('GITHUB_EVENT_NAME', ''))
    p.add_argument('--ref', default=os.environ.get('GITHUB_REF', ''))
    p.add_argument('--sha', default=os.environ.get('GITHUB_SHA', ''))
    p.add_argument('--repo', default=os.environ.get('GITHUB_REPOSITORY', ''))
    p.add_argument('--channel', default='')
    p.add_argument('--publish', default='true')
    p.add_argument('--nightly-tag', default='')
    p.add_argument('--gate-only', default='false')
    p.add_argument('--stable-exception', default='false')
    p.add_argument('--stable-sha', default='')
    p.add_argument('--exception-reason', default='')
    p.add_argument('--date', help='JJJJMMTT; Vorgabe: heute (UTC)')

    p = sub.add_parser('check-source')
    p.add_argument('--base-version', required=True)

    p = sub.add_parser('set-version')
    p.add_argument('--version', required=True)
    p.add_argument('--build', required=True)

    p = sub.add_parser('notes')
    p.add_argument('--base-version', required=True)
    p.add_argument('--out', required=True, type=Path)
    p.add_argument('--require', action='store_true', help='fehlender Abschnitt ist ein Fehler')

    p = sub.add_parser('check-assets')
    p.add_argument('--version', required=True)
    p.add_argument('--dir', default='installer', type=Path)
    p.add_argument('--platform', choices=PLATFORMS)

    p = sub.add_parser('bump-pr')
    p.add_argument('--repo', default=os.environ.get('GITHUB_REPOSITORY', ''))
    p.add_argument('--released', required=True)

    p = sub.add_parser('core-label')
    p.add_argument('--repo', default=os.environ.get('GITHUB_REPOSITORY', ''))
    p.add_argument('--pr', required=True, type=int)

    p = sub.add_parser('publish')
    p.add_argument('--repo', default=os.environ.get('GITHUB_REPOSITORY', ''))
    p.add_argument('--sha', default=os.environ.get('GITHUB_SHA', ''))
    p.add_argument('--channel', required=True, choices=['nightly', 'stable'])
    p.add_argument('--nightly-tag', default='')
    p.add_argument('--stable-exception', default='false')
    p.add_argument('--exception-reason', default='')
    p.add_argument('--tag', required=True)
    p.add_argument('--version', required=True)
    p.add_argument('--notes-file', required=True, type=Path)
    p.add_argument('--dir', required=True, type=Path)

    args = parser.parse_args(argv)
    try:
        if args.command == 'plan':
            env = {'event': args.event, 'ref': args.ref, 'sha': args.sha, 'repo': args.repo,
                   'channel': args.channel, 'publish': flag(args.publish),
                   'nightly_tag': args.nightly_tag, 'gate_only': flag(args.gate_only),
                   'stable_exception': flag(args.stable_exception or 'false'), 'stable_sha': args.stable_sha,
                   'exception_reason': args.exception_reason}
            result = plan(env, args.date)
            if result['stable_exception'] == 'true' and os.environ.get('GITHUB_STEP_SUMMARY'):
                with open(os.environ['GITHUB_STEP_SUMMARY'], 'a', encoding='utf-8') as handle:
                    handle.write(f"### Stable-Ausnahme zur Bestätigung\n\nCommit: `{result['sha']}`\n\n"
                                 f"Zielversion: `{result['version']}` · Tag: `{result['tag']}`\n\n"
                                 f"Begründung: {result['exception_reason']}\n\n"
                                 "Der andere Maintainer muss diesem Stand im Environment stable zustimmen.\n")
            write_output(result)
        elif args.command == 'check-source':
            actual = read_pubspec_version()
            if actual != args.base_version:
                raise ReleaseError(f'pubspec.yaml im gewählten Commit trägt {actual}, erwartet ist {args.base_version}.')
        elif args.command == 'set-version':
            set_pubspec_version(args.version, args.build)
        elif args.command == 'notes':
            text = changelog_section(args.base_version)
            if text is None:
                message = f'In CHANGELOG.md fehlt ein Abschnitt „{args.base_version}“ mit Inhalt.'
                if args.require:
                    raise ReleaseError(message)
                print(f'::warning::{message}')
                text = ''
            args.out.write_text(text + '\n' if text else '', encoding='utf-8')
        elif args.command == 'check-assets':
            problems = check_assets(args.dir, args.version, args.platform)
            if problems:
                raise ReleaseError('Pakete unvollständig: ' + '; '.join(problems))
            for name in expected_files(args.version, args.platform):
                print(f'{name} ({(args.dir / name).stat().st_size} Bytes)')
        elif args.command == 'bump-pr':
            print(open_bump_pr(args.repo, args.released))
        elif args.command == 'core-label':
            print('kern' if core_label(args.repo, args.pr) else 'kein Kern')
        elif args.command == 'publish':
            publish(args.repo, args.sha, args.channel, args.tag, args.version, args.notes_file, args.dir, args.nightly_tag,
                    flag(args.stable_exception or 'false'), args.exception_reason)
    except (ReleaseError, CommandError) as error:
        print(f'::error::{error}')
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
