#!/usr/bin/env python3
"""Sammelt Projektdaten für den regelmäßigen Projektbericht (.github/workflows/projektbericht.yml).

Das Skript läuft auf GitHub-Runnern und in lokalen Tests; die App braucht es nicht.
Es sammelt kompakte Rohdaten über GitHub-API und Git, ermittelt ob im Zeitraum
Bewegung war (`has_activity`), schreibt die Eingabe für `actions/ai-inference`
und erzeugt zusätzlich einen vollständigen deterministischen Markdown-Fallback.
"""
import argparse
from datetime import datetime, timedelta, timezone
from email.message import EmailMessage
from html.parser import HTMLParser
import json
import os
from pathlib import Path
import re
import smtplib
import ssl
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import ci_release  # noqa: E402

OFFICIAL_REPO = ci_release.OFFICIAL_REPO
MAINTAINER_ASSOCIATIONS = frozenset({'OWNER', 'MEMBER', 'COLLABORATOR'})
ASK_PATTERN = re.compile(r'(?i)(?:\*{0,2}kind\s*:\s*\*{0,2}\s*ask\b)')
STALE_ASSIGNEE_DAYS = 14
MAX_GLOSSARY_DIFF_CHARS = 6000
# Sizes of the files AI sessions read, compared over a window long enough to
# show slow growth. Purely informative: nothing is ever blocked by it.
FILE_SIZE_DAYS = 30
FILE_SIZE_NOTABLE_PERCENT = 10
FILE_SIZE_PATHS = ('CLAUDE.md', 'README.md', 'skills')
FILE_SIZE_PATTERN = re.compile(r'CLAUDE\.md|README\.md|skills/[^/]+/SKILL\.md')


def run(*args):
    """Führt einen Befehl aus und gibt stdout zurück (in Tests ersetzt)."""
    result = subprocess.run(args, capture_output=True, text=True, encoding='utf-8')
    if result.returncode != 0:
        raise ci_release.CommandError(args, result.returncode, result.stderr)
    return result.stdout


def api(path):
    """Fragt die GitHub-API; 404 ergibt None."""
    try:
        return json.loads(run('gh', 'api', path) or 'null')
    except ci_release.CommandError as error:
        if 'HTTP 404' in error.stderr:
            return None
        raise


def api_pages(path):
    """Liest alle Seiten einer GitHub-Listenabfrage."""
    sep = '&' if '?' in path else '?'
    page = 1
    while True:
        rows = api(f'{path}{sep}per_page=100&page={page}')
        if not isinstance(rows, list):
            raise RuntimeError(f'GitHub-Liste konnte nicht gelesen werden: {path}')
        yield from rows
        if len(rows) < 100:
            return
        page += 1


def parse_iso(value):
    """Parst einen GitHub-ISO-Zeitstempel in UTC."""
    if not value:
        return None
    return datetime.fromisoformat(value.replace('Z', '+00:00')).astimezone(timezone.utc)


def label_names(item):
    """Liefert die Label-Namen eines Issues oder PRs als Menge."""
    return {label['name'] for label in item.get('labels', []) if isinstance(label, dict) and label.get('name')}


def is_ask_pr(pr):
    """Erkennt offene Ask-PRs anhand des PR-Texts oder eines Release-Zielzweigs (Hotfix)."""
    base_ref = (pr.get('base') or {}).get('ref') or ''
    if base_ref.startswith('release/'):
        return True
    return bool(ASK_PATTERN.search(pr.get('body') or ''))


def pending_ask_reviews(repo):
    """Collect merged Ask PRs across all dates, until human post-review."""
    # Earlier Ask PRs required agreement before merge.
    review_start = '2026-12-23T00:00:00Z'
    maintainers = {'matthiasgruenwald': 'Matthias', 'topse': 'Tobias'}
    pending = []
    for pr in api_pages(f'repos/{repo}/pulls?state=closed&sort=updated&direction=desc'):
        if pr.get('updated_at') and pr['updated_at'] < review_start:
            break
        if (not pr.get('merged_at') or pr['merged_at'] < review_start
                or 'post-reviewed' in label_names(pr) or not is_ask_pr(pr)):
            continue
        author = (pr.get('user') or {}).get('login', '')
        reviewers = [name for login, name in maintainers.items() if login != author.lower()]
        url = f'https://github.com/{repo}/pull/{pr["number"]}'
        pending.append({
            'number': pr['number'], 'title': pr['title'], 'author': author,
            'reviewers': reviewers, 'url': url, 'diff_url': url + '/files',
            'merged_at': pr['merged_at'],
        })
    return sorted(pending, key=lambda pr: pr['merged_at'])


def is_third_party_pr(pr):
    """Erkennt PRs von Personen außerhalb der Maintainer/Collaborators."""
    assoc = (pr.get('author_association') or '').upper()
    return assoc not in MAINTAINER_ASSOCIATIONS


def read_glossary_diff(since_iso, head_ref='HEAD'):
    """Liest Änderungen an GLOSSARY.md, die seit `since_iso` auf dem Hauptzweig gelandet sind."""
    base = run('git', 'rev-list', '-1', '--first-parent', f'--before={since_iso}', head_ref).strip()
    if base:
        output = run('git', 'diff', f'{base}..{head_ref}', '--', 'GLOSSARY.md').strip()
    else:
        output = run('git', 'log', f'--since={since_iso}', '--first-parent', '-p', '--', 'GLOSSARY.md').strip()
    if len(output) > MAX_GLOSSARY_DIFF_CHARS:
        return output[:MAX_GLOSSARY_DIFF_CHARS] + '\n… [gekürzt]'
    return output


def tree_file_sizes(ref):
    """Bytes per watched file in the commit `ref`."""
    sizes = {}
    for line in run('git', 'ls-tree', '-r', '-l', ref, '--', *FILE_SIZE_PATHS).splitlines():
        meta, path = line.split('\t', 1)
        if FILE_SIZE_PATTERN.fullmatch(path):
            sizes[path] = int(meta.split()[3])
    return sizes


def file_size_report(now, head_ref):
    """Current size of each watched file, the size FILE_SIZE_DAYS ago and the line for the report."""
    since_iso = (now - timedelta(days=FILE_SIZE_DAYS)).strftime('%Y-%m-%dT%H:%M:%SZ')
    base = run('git', 'rev-list', '-1', '--first-parent', f'--before={since_iso}', head_ref).strip()
    before = tree_file_sizes(base) if base else {}
    files = []
    parts = []
    grown_issues = set()
    for path, size in sorted(tree_file_sizes(head_ref).items()):
        old = before.get(path)
        percent = round((size - old) * 100 / old) if old else None
        notable = bool(old) and (size - old) * 100 > old * FILE_SIZE_NOTABLE_PERCENT
        files.append({'path': path, 'bytes': size, 'bytes_before': old,
                      'growth_percent': percent, 'notable': notable})
        name = path.split('/')[1] + '-Skill' if path.startswith('skills/') else path
        change = 'ohne Vergleich' if percent is None else f'{percent:+d} %'
        part = f'{name} {round(size / 1000)} kB ({change})'
        if notable:
            part = f'**{part}**'
            grown_issues.add('#816' if path.startswith('skills/') else '#817')
        parts.append(part)
    line = f'Dateien für KI-Sitzungen, Veränderung in {FILE_SIZE_DAYS} Tagen: ' + ' · '.join(parts)
    if grown_issues:
        line = f'⚠️ {line} – spürbar gewachsen, Aufteilen: {", ".join(sorted(grown_issues))}'
    else:
        line += ' (Aufteilen: #816, #817)'
    return {'since': since_iso, 'notable': bool(grown_issues), 'files': files, 'line': line}


def latest_releases(repo):
    """Ermittelt das letzte stabile Release und die letzte Nightly (paginiert)."""
    stable = None
    nightly = None
    for rel in api_pages(f'repos/{repo}/releases'):
        if rel.get('draft'):
            continue
        if rel.get('prerelease') and nightly is None:
            nightly = {'tag': rel['tag_name'], 'published_at': rel.get('published_at') or rel.get('created_at') or ''}
        elif not rel.get('prerelease') and stable is None:
            stable = {'tag': rel['tag_name'], 'published_at': rel.get('published_at') or rel.get('created_at') or ''}
        if stable and nightly:
            break
    return {'stable': stable, 'nightly': nightly}


def collect_report_data(repo, days, now=None, head_sha=None, codeowners=ci_release.CODEOWNERS):
    """Sammelt alle vier Berichtsblöcke für das Zeitfenster [now - days, now]."""
    if days < 1:
        raise ValueError('days muss mindestens 1 sein.')
    now = now or datetime.now(timezone.utc)
    since = now - timedelta(days=days)
    since_iso = since.strftime('%Y-%m-%dT%H:%M:%SZ')

    # 1. Kern-PRs ohne post-reviewed im aktuellen Stand, nur als Information.
    sha = head_sha or run('git', 'rev-parse', 'HEAD').strip()
    unreviewed_core = []
    try:
        unreviewed_core = ci_release.unreviewed_core_prs(repo, sha, codeowners)
    except Exception as exc:
        unreviewed_core = [f'Prüfung fehlgeschlagen: {exc}']

    # 2. Offene PRs: Ask, Dritte & neu eröffnete PRs im Zeitraum.
    open_prs = list(api_pages(f'repos/{repo}/pulls?state=open'))
    ask_prs = []
    third_party_prs = []
    new_open_prs = []
    for pr in open_prs:
        created = parse_iso(pr.get('created_at'))
        entry = {
            'number': pr['number'],
            'title': pr['title'],
            'author': (pr.get('user') or {}).get('login', '?'),
            'draft': bool(pr.get('draft')),
            'base': (pr.get('base') or {}).get('ref', 'main'),
        }
        if created and created >= since:
            new_open_prs.append(entry)
        if is_ask_pr(pr):
            ask_prs.append(entry)
        if is_third_party_pr(pr):
            third_party_prs.append(entry)

    # 3. Gemergte PRs im Zeitraum (absteigend nach updated_at, frühzeitig abbrechen).
    merged_prs = []
    for pr in api_pages(f'repos/{repo}/pulls?state=closed&sort=updated&direction=desc'):
        updated = parse_iso(pr.get('updated_at'))
        if updated and updated < since:
            break
        merged_at = parse_iso(pr.get('merged_at'))
        if merged_at and merged_at >= since:
            merged_prs.append({
                'number': pr['number'],
                'title': pr['title'],
                'author': (pr.get('user') or {}).get('login', '?'),
                'labels': sorted(label_names(pr)),
                'merged_at': pr['merged_at'],
            })

    # 4. Offene Issues: discussion, needs-triage, verwaiste Zuweisungen, freie ready-for-agent, neu im Zeitraum.
    open_issues = [item for item in api_pages(f'repos/{repo}/issues?state=open') if 'pull_request' not in item]
    discussions = []
    needs_triage = []
    stale_assigned = []
    free_ready_for_agent = []
    new_issues = []
    stale_cutoff = now - timedelta(days=STALE_ASSIGNEE_DAYS)

    for issue in open_issues:
        labels = label_names(issue)
        created = parse_iso(issue.get('created_at'))
        updated = parse_iso(issue.get('updated_at'))
        assignees = [a['login'] for a in issue.get('assignees', []) if isinstance(a, dict) and a.get('login')]
        age_days = max(0, (now - created).days) if created else 0
        summary = {
            'number': issue['number'],
            'title': issue['title'],
            'author': (issue.get('user') or {}).get('login', '?'),
            'assignees': assignees,
            'labels': sorted(labels),
            'age_days': age_days,
        }
        if created and created >= since:
            new_issues.append(summary)
        if 'discussion' in labels:
            discussions.append(summary)
        if 'needs-triage' in labels:
            needs_triage.append(summary)
        if assignees and updated and updated < stale_cutoff:
            stale_assigned.append({**summary, 'inactive_days': (now - updated).days})
        if 'ready-for-agent' in labels and not assignees:
            free_ready_for_agent.append(summary)

    discussions.sort(key=lambda item: -item['age_days'])
    stale_assigned.sort(key=lambda item: -item['inactive_days'])

    # 5. Geschlossene Issues im Zeitraum (und neu angelegte, die im selben Zeitraum schon geschlossen wurden).
    closed_issues = []
    seen_new_numbers = {i['number'] for i in new_issues}
    for issue in api_pages(f'repos/{repo}/issues?state=closed&since={since_iso}'):
        if 'pull_request' in issue:
            continue
        created = parse_iso(issue.get('created_at'))
        if created and created >= since and issue['number'] not in seen_new_numbers:
            seen_new_numbers.add(issue['number'])
            new_issues.append({
                'number': issue['number'],
                'title': issue['title'],
                'author': (issue.get('user') or {}).get('login', '?'),
                'assignees': [a['login'] for a in issue.get('assignees', []) if isinstance(a, dict) and a.get('login')],
                'labels': sorted(label_names(issue)),
                'age_days': max(0, (now - created).days),
            })
        closed_at = parse_iso(issue.get('closed_at'))
        if closed_at and closed_at >= since:
            closed_issues.append({
                'number': issue['number'],
                'title': issue['title'],
                'state_reason': issue.get('state_reason') or 'completed',
                'closed_at': issue['closed_at'],
            })

    # 6. GLOSSARY.md-Diff & Releases.
    glossary_diff = read_glossary_diff(since_iso, head_ref=sha)
    releases = latest_releases(repo)

    has_activity = bool(merged_prs or new_open_prs or new_issues or closed_issues or glossary_diff)

    return {
        'repo': repo,
        'days': days,
        'since': since_iso,
        'until': now.strftime('%Y-%m-%dT%H:%M:%SZ'),
        'has_activity': has_activity,
        'action_needed': {
            'unreviewed_core_prs': unreviewed_core,
            'ask_prs': ask_prs,
            'pending_ask_reviews': pending_ask_reviews(repo),
            'third_party_prs': third_party_prs,
            'discussions': discussions,
        },
        'glossary_diff': glossary_diff,
        'file_sizes': file_size_report(now, sha),
        'activity': {
            'merged_prs': merged_prs,
            'new_issues': new_issues,
            'closed_issues': closed_issues,
            'releases': releases,
        },
        'backlog': {
            'open_issues_total': len(open_issues),
            'needs_triage': needs_triage[:15],
            'needs_triage_total': len(needs_triage),
            'stale_assigned': stale_assigned[:10],
            'stale_assigned_total': len(stale_assigned),
            'free_ready_for_agent': free_ready_for_agent[:10],
            'free_ready_for_agent_total': len(free_ready_for_agent),
        },
    }


def render_fallback_markdown(data, fallback_note=False):
    """Erzeugt einen vollständigen deterministischen Markdown-Bericht in 4 Blöcken."""
    lines = []
    since_date = data['since'][:10]
    until_date = data['until'][:10]
    lines.append(f'# moocp – Projektbericht ({since_date} bis {until_date})')
    lines.append('')
    # The overview the HTML report calls cockpit.
    lines.append(data['file_sizes']['line'])
    lines.append('')
    if fallback_note:
        lines.append('> Hinweis: Deterministischer Bericht ohne KI-Zusammenfassung (Fallback).')
        lines.append('')

    # Block 1: Handlungsbedarf
    act = data['action_needed']
    lines.append('## 1. Handlungsbedarf zuerst')
    lines.append('')
    core = act['unreviewed_core_prs']
    if core:
        lines.append(f'- **Kern-PRs ohne `post-reviewed` (Information, keine Release-Sperre):** {", ".join(core)}')
    else:
        lines.append('- **Kern-PRs ohne `post-reviewed`:** keine')

    for name in ('Tobias', 'Matthias'):
        pending = [pr for pr in act.get('pending_ask_reviews', []) if name in pr['reviewers']]
        if pending:
            lines.append(f'### Ask-PRs, die {name} dringend prüfen muss')
            for pr in pending:
                lines.append(f"- [#{pr['number']}: {pr['title']}]({pr['diff_url']}) – prüfen, bei Bedarf besprechen oder rückgängig machen.")

    if act['ask_prs']:
        items = ', '.join(f"#{p['number']} ({p['title']} – @{p['author']})" for p in act['ask_prs'])
        lines.append(f'- **Offene Ask-PRs:** {items}')
    else:
        lines.append('- **Offene Ask-PRs:** keine')

    if act['third_party_prs']:
        items = ', '.join(f"#{p['number']} ({p['title']} – @{p['author']})" for p in act['third_party_prs'])
        lines.append(f'- **Offene PRs Dritter:** {items}')
    else:
        lines.append('- **Offene PRs Dritter:** keine')

    disc = act['discussions']
    lines.append(f'- **Offene `discussion`-Issues ({len(disc)}):**')
    if disc:
        for item in disc[:10]:
            lines.append(f"  - #{item['number']} ({item['age_days']}d): {item['title']}")
        if len(disc) > 10:
            lines.append(f'  - … und {len(disc) - 10} weitere')
    else:
        lines.append('  - keine')
    lines.append('')

    # Block 2: Fachsprache
    lines.append('## 2. Fachsprache (`GLOSSARY.md`)')
    lines.append('')
    if data['glossary_diff']:
        lines.append('Im Zeitraum gab es Änderungen an `GLOSSARY.md` (beim nächsten Treffen ansprechen):')
        lines.append('')
        lines.append('```diff')
        lines.append(data['glossary_diff'])
        lines.append('```')
    else:
        lines.append('Keine Änderungen an `GLOSSARY.md` im Zeitraum.')
    lines.append('')

    # Block 3: Was passiert ist
    ev = data['activity']
    lines.append('## 3. Was passiert ist')
    lines.append('')
    rel = ev['releases']
    stable_txt = f"{rel['stable']['tag']} ({rel['stable']['published_at'][:10]})" if rel.get('stable') else 'keins'
    nightly_txt = f"{rel['nightly']['tag']} ({rel['nightly']['published_at'][:10]})" if rel.get('nightly') else 'keine'
    lines.append(f'- **Release-Stand:** Stable `{stable_txt}` · letzte Nightly `{nightly_txt}`')
    lines.append(f"- **Gemergte PRs ({len(ev['merged_prs'])}):**")
    for pr in ev['merged_prs']:
        lines.append(f"  - #{pr['number']}: {pr['title']} (@{pr['author']})")
    if not ev['merged_prs']:
        lines.append('  - keine')

    lines.append(f"- **Neue Issues ({len(ev['new_issues'])}):**")
    for issue in ev['new_issues']:
        lines.append(f"  - #{issue['number']}: {issue['title']} (@{issue['author']})")
    if not ev['new_issues']:
        lines.append('  - keine')

    lines.append(f"- **Geschlossene Issues ({len(ev['closed_issues'])}):**")
    for issue in ev['closed_issues']:
        lines.append(f"  - #{issue['number']}: {issue['title']}")
    if not ev['closed_issues']:
        lines.append('  - keine')
    lines.append('')

    # Block 4: Backlog-Hygiene
    bg = data['backlog']
    lines.append('## 4. Backlog-Hygiene')
    lines.append('')
    lines.append(f"- **Offene Issues gesamt:** {bg['open_issues_total']}")
    triage_list = ', '.join(f"#{i['number']}" for i in bg['needs_triage']) or 'keine'
    lines.append(f"- **`needs-triage` ({bg['needs_triage_total']}):** {triage_list}")
    stale_list = ', '.join(
        f"#{i['number']} ({', '.join('@' + a for a in i['assignees'])}, {i['inactive_days']}d)"
        for i in bg['stale_assigned']
    ) or 'keine'
    lines.append(f"- **Verwaiste Zuweisungen (>{STALE_ASSIGNEE_DAYS}d inaktiv, {bg['stale_assigned_total']}):** {stale_list}")
    rfa_list = ', '.join(f"#{i['number']} ({i['title']})" for i in bg['free_ready_for_agent']) or 'keine'
    lines.append(f"- **Freie `ready-for-agent`-Issues ({bg['free_ready_for_agent_total']}):** {rfa_list}")
    lines.append('')
    return '\n'.join(lines)


def render_prompt_input(data):
    """Formatiert die gesammelten Rohdaten kompakt als Benutzereingabe für das KI-Modell."""
    return (
        f'Erstelle den Projektbericht für `{data["repo"]}` '
        f'(Zeitraum: {data["since"][:10]} bis {data["until"][:10]}, {data["days"]} Tage).\n\n'
        'Rohdaten (JSON):\n'
        '```json\n'
        f'{json.dumps(data, ensure_ascii=False, indent=2)}\n'
        '```\n'
    )


def write_github_output(path, values):
    """Schreibt Schlüssel=Wert-Zeilen in $GITHUB_OUTPUT."""
    with open(path, 'a', encoding='utf-8') as handle:
        for key, value in values.items():
            handle.write(f'{key}={value}\n')


def parse_recipients(raw):
    """Zerlegt kommagetrennte oder semikolongetrennte Empfängeradressen."""
    return [addr.strip() for addr in re.split(r'[,;\n]+', raw or '') if addr.strip()]


def build_report_email(sender, recipients, period_label, report_text, run_url='', artifact_url=''):
    """Erstellt die UTF-8-E-Mail mit Links, Berichtstext und Markdown-Anhang."""
    msg = EmailMessage()
    msg['Subject'] = f'moocp Projektbericht ({period_label})'
    msg['From'] = sender
    msg['To'] = ', '.join(recipients)

    header_lines = [f'Der neue Projektbericht für moocp ({period_label}) liegt bereit.']
    if artifact_url:
        header_lines.append(f'Artefakt herunterladen: {artifact_url}')
    if run_url:
        header_lines.append(f'GitHub-Actions-Lauf (mit Summary): {run_url}')
    header_lines.append('')
    header_lines.append('---')
    header_lines.append('')
    msg.set_content('\n'.join(header_lines) + report_text, subtype='plain', charset='utf-8')
    msg.add_attachment(
        report_text.encode('utf-8'),
        maintype='text',
        subtype='markdown',
        filename=f'projektbericht-{period_label}.md',
    )
    return msg


def send_report_email(env, report_file, period_label, run_url='', artifact_url=''):
    """Verschickt den Bericht per SMTP, wenn REPORT_SMTP_HOST und REPORT_MAIL_TO gesetzt sind."""
    host = (env.get('REPORT_SMTP_HOST') or '').strip()
    recipients = parse_recipients(env.get('REPORT_MAIL_TO'))
    if not host or not recipients:
        return False

    port = int((env.get('REPORT_SMTP_PORT') or '587').strip())
    user = (env.get('REPORT_SMTP_USER') or '').strip()
    password = env.get('REPORT_SMTP_PASS') or ''
    sender = (env.get('REPORT_MAIL_FROM') or user).strip()
    if not sender:
        raise ValueError('REPORT_MAIL_FROM oder REPORT_SMTP_USER muss gesetzt sein.')

    report_text = Path(report_file).read_text(encoding='utf-8')
    msg = build_report_email(
        sender=sender,
        recipients=recipients,
        period_label=period_label,
        report_text=report_text,
        run_url=run_url,
        artifact_url=artifact_url,
    )
    context = ssl.create_default_context()
    if port == 465:
        with smtplib.SMTP_SSL(host, port, timeout=30, context=context) as smtp:
            if user:
                smtp.login(user, password)
            smtp.send_message(msg)
    else:
        with smtplib.SMTP(host, port, timeout=30) as smtp:
            smtp.starttls(context=context)
            if user:
                smtp.login(user, password)
            smtp.send_message(msg)
    return True


FORBIDDEN_REPORT_TAGS = frozenset({'script', 'style', 'button', 'details', 'iframe'})
STYLE_DISPLAY_RE = re.compile(r'(?:^|;)\s*display\s*:', re.IGNORECASE)


class _ReportHtmlChecker(HTMLParser):
    """Prüft einen HTML-Projektbericht auf Moodle-Verträglichkeit und Sprungmarken."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.errors = []
        self.ids = set()
        self.anchor_hrefs = []

    def handle_starttag(self, tag, attrs):
        tag_lower = tag.lower()
        if tag_lower in FORBIDDEN_REPORT_TAGS:
            self.errors.append(f'Verbotenes Tag <{tag_lower}> gefunden.')
        attr_map = {}
        for name, value in attrs:
            attr_lower = name.lower()
            attr_map[attr_lower] = value
            if attr_lower.startswith('data-'):
                self.errors.append(f'Verbotenes Attribut {attr_lower} gefunden.')
            if attr_lower == 'style' and value and STYLE_DISPLAY_RE.search(value):
                self.errors.append(
                    'Verbotenes display: im style-Attribut gefunden (wird von Moodle gestrichen).'
                )
            if attr_lower == 'id' and value:
                self.ids.add(value)
        href = attr_map.get('href') or ''
        if tag_lower == 'a' and href:
            if href.startswith('#') and len(href) > 1:
                self.anchor_hrefs.append(href[1:])
            elif not href.startswith('#'):
                if (attr_map.get('target') or '').lower() != '_blank':
                    self.errors.append(
                        f'Externer Link {href} braucht target="_blank".'
                    )


def check_report_html(html_text):
    """Gibt eine Liste gefundener HTML-Verstöße zurück (leer = gültig)."""
    if not html_text or not html_text.strip():
        return ['Berichtsdatei ist leer.']
    checker = _ReportHtmlChecker()
    checker.feed(html_text)
    checker.close()
    for target in checker.anchor_hrefs:
        if target not in checker.ids:
            checker.errors.append(f'Sprungmarke #{target} hat kein passendes id-Attribut.')
    return list(dict.fromkeys(checker.errors))


def main(argv=None):
    parser = argparse.ArgumentParser(description='Projektdaten für den regelmäßigen moocp-Bericht sammeln.')
    sub = parser.add_subparsers(dest='command', required=True)

    collect = sub.add_parser('collect', help='Rohdaten sammeln, Prompt-Eingabe und Fallback schreiben.')
    collect.add_argument('--repo', default=OFFICIAL_REPO)
    collect.add_argument('--days', type=int, default=3)
    collect.add_argument('--prompt-out', required=True)
    collect.add_argument('--fallback-out', required=True)
    collect.add_argument('--github-output', default=os.environ.get('GITHUB_OUTPUT', ''))
    collect.add_argument('--force', action='store_true', help='Auch ohne Änderungen has_activity=true setzen.')
    collect.add_argument('--now', default='', help='Optionaler UTC-Zeitstempel (ISO-8601) für Tests.')

    mail = sub.add_parser('send-mail', help='Fertigen Projektbericht per SMTP versenden, falls Secrets gesetzt sind.')
    mail.add_argument('--report-file', required=True)
    mail.add_argument('--period-label', required=True)
    mail.add_argument('--run-url', default='')
    mail.add_argument('--artifact-url', default='')

    check = sub.add_parser('check', help='Fertigen HTML-Projektbericht auf verbotene Tags, Styles und Sprungmarken prüfen.')
    check.add_argument('--report-file', required=True)

    args = parser.parse_args(argv)
    if args.command == 'collect':
        now = parse_iso(args.now) if args.now else None
        data = collect_report_data(args.repo, args.days, now=now)
        should_run = data['has_activity'] or args.force

        Path(args.prompt_out).parent.mkdir(parents=True, exist_ok=True)
        Path(args.prompt_out).write_text(render_prompt_input(data), encoding='utf-8')

        Path(args.fallback_out).parent.mkdir(parents=True, exist_ok=True)
        Path(args.fallback_out).write_text(
            render_fallback_markdown(data, fallback_note=True),
            encoding='utf-8',
        )

        if args.github_output:
            write_github_output(args.github_output, {
                'has_activity': 'true' if should_run else 'false',
                'period_label': f'{data["since"][:10]}_{data["until"][:10]}',
            })
        return 0
    if args.command == 'send-mail':
        sent = send_report_email(
            os.environ,
            report_file=args.report_file,
            period_label=args.period_label,
            run_url=args.run_url,
            artifact_url=args.artifact_url,
        )
        print('Projektbericht per E-Mail versendet.' if sent else 'SMTP-Secrets nicht gesetzt – E-Mail übersprungen.')
        return 0
    if args.command == 'check':
        html_text = Path(args.report_file).read_text(encoding='utf-8')
        errors = check_report_html(html_text)
        if errors:
            for err in errors:
                print(err, file=sys.stderr)
            return 1
        print('HTML-Prüfung bestanden.')
        return 0
    return 1


if __name__ == '__main__':
    sys.exit(main())
