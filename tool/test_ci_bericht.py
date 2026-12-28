"""Unit-Tests für tool/ci_bericht.py mit simulierter GitHub-API und Git-Ausgabe.

Aufruf: python3 tool/test_ci_bericht.py -v
"""
from datetime import datetime, timezone
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import ci_bericht  # noqa: E402


NOW = datetime(2026, 12, 14, 18, 0, tzinfo=timezone.utc)


class FakeBackend:
    """Simuliert `gh api` und `git` für `ci_bericht.run`."""

    def __init__(self):
        self.open_pulls = []
        self.closed_pulls = []
        self.open_issues = []
        self.closed_issues = []
        self.releases = []
        self.releases_page2 = []
        self.glossary_diff = ''
        self.head_sha = 'a' * 40
        self.base_sha = 'b' * 40
        self.sizes_now = {}
        self.sizes_before = {}

    def __call__(self, *args):
        if args[:2] == ('git', 'rev-parse'):
            return self.head_sha + '\n'
        if args[:2] == ('git', 'rev-list'):
            return self.base_sha + '\n'
        if args[:2] == ('git', 'ls-tree'):
            sizes = self.sizes_before if args[4] == self.base_sha else self.sizes_now
            return ''.join(f'100644 blob {"c" * 40} {size:>7}\t{path}\n' for path, size in sizes.items())
        if args[:2] == ('git', 'diff'):
            return self.glossary_diff
        if args[:2] == ('git', 'log'):
            return self.glossary_diff
        if args[:2] == ('gh', 'api'):
            path = args[2]
            if 'pulls?state=open' in path:
                return json.dumps(self.open_pulls if path.endswith('&page=1') else [])
            if 'pulls?state=closed' in path:
                return json.dumps(self.closed_pulls if path.endswith('&page=1') else [])
            if 'issues?state=open' in path:
                return json.dumps(self.open_issues if path.endswith('&page=1') else [])
            if 'issues?state=closed' in path:
                return json.dumps(self.closed_issues if path.endswith('&page=1') else [])
            if '/releases?' in path:
                if path.endswith('&page=1'):
                    return json.dumps(self.releases)
                if path.endswith('&page=2'):
                    return json.dumps(self.releases_page2)
                return json.dumps([])
        raise AssertionError(f'Unerwarteter Befehl: {args}')


class ReportCollectorTest(unittest.TestCase):
    def test_pending_ask_reviews_survive_window_and_disappear_after_review(self):
        fake = FakeBackend()
        def pr(number, author, **extra):
            return dict(number=number, title='Rule change', user={'login': author},
                        body='**Kind: Ask**', merged_at='2026-12-23T10:00:00Z', **extra)
        fake.closed_pulls = [pr(1, 'matthiasgruenwald'), pr(2, 'topse'),
                             pr(3, 'topse', labels=[{'name': 'post-reviewed'}]),
                             dict(number=4, title='Closed', body='**Kind: Ask**'),
                             pr(5, 'external'),
                             dict(pr(6, 'topse'), merged_at='2026-12-01T10:00:00Z')]
        with patch.object(ci_bericht, 'run', fake), \
             patch.object(ci_bericht.ci_release, 'unreviewed_core_prs', return_value=[]):
            data = ci_bericht.collect_report_data(ci_bericht.OFFICIAL_REPO, days=1, now=datetime(2027, 1, 10, tzinfo=timezone.utc))
        pending = data['action_needed']['pending_ask_reviews']
        self.assertEqual([p['number'] for p in pending], [1, 2, 5])
        self.assertEqual(pending[0]['reviewers'], ['Tobias'])
        self.assertEqual(pending[1]['reviewers'], ['Matthias'])
        self.assertEqual(pending[2]['reviewers'], ['Matthias', 'Tobias'])
        self.assertTrue(pending[0]['diff_url'].endswith('/pull/1/files'))
        self.assertIn('Tobias dringend prüfen muss', ci_bericht.render_fallback_markdown(data))

    def test_pending_reviews_stop_before_loading_historical_pages(self):
        def pages(path):
            yield {'updated_at': '2026-12-22T00:00:00Z'}
            raise AssertionError('Historical pages must not be loaded')
        with patch.object(ci_bericht, 'api_pages', pages):
            self.assertEqual(ci_bericht.pending_ask_reviews(ci_bericht.OFFICIAL_REPO), [])

    def test_empty_window_sets_has_activity_false(self):
        fake = FakeBackend()
        with patch.object(ci_bericht, 'run', fake), \
             patch.object(ci_bericht.ci_release, 'unreviewed_core_prs', return_value=[]):
            data = ci_bericht.collect_report_data(ci_bericht.OFFICIAL_REPO, days=3, now=NOW)
        self.assertFalse(data['has_activity'])
        self.assertEqual(data['action_needed']['unreviewed_core_prs'], [])

    def test_collects_all_four_blocks_and_filters_window(self):
        fake = FakeBackend()
        fake.open_pulls = [
            {
                'number': 501,
                'title': 'Regeländerung',
                'user': {'login': 'alice'},
                'body': '**Kind: Ask** (ändert CONTRIBUTING.md)',
                'draft': False,
                'base': {'ref': 'main'},
                'author_association': 'MEMBER',
            },
            {
                'number': 502,
                'title': 'Externer Beitrag',
                'user': {'login': 'contrib'},
                'body': '**Kind: Show**',
                'draft': False,
                'base': {'ref': 'main'},
                'author_association': 'FIRST_TIME_CONTRIBUTOR',
            },
            {
                'number': 503,
                'title': 'Hotfix',
                'user': {'login': 'bob'},
                'body': 'Fix für 0.13',
                'draft': False,
                'base': {'ref': 'release/0.13'},
                'author_association': 'OWNER',
            },
        ]
        fake.closed_pulls = [
            {
                'number': 414,
                'title': 'PR-Ablauf geändert',
                'user': {'login': 'alice'},
                'labels': [{'name': 'kern'}],
                'updated_at': '2026-12-14T10:00:00Z',
                'merged_at': '2026-12-14T10:00:00Z',
            },
            {
                'number': 300,
                'title': 'Alter PR',
                'user': {'login': 'alice'},
                'labels': [],
                'updated_at': '2026-11-01T10:00:00Z',
                'merged_at': '2026-11-01T10:00:00Z',
            },
        ]
        fake.open_issues = [
            {
                'number': 24,
                'title': 'Sperrliste',
                'user': {'login': 'alice'},
                'assignees': [],
                'labels': [{'name': 'discussion'}, {'name': 'bug'}],
                'created_at': '2026-11-05T10:00:00Z',
                'updated_at': '2026-11-06T10:00:00Z',
            },
            {
                'number': 409,
                'title': 'Projektbericht',
                'user': {'login': 'alice'},
                'assignees': [{'login': 'alice'}],
                'labels': [{'name': 'needs-triage'}],
                'created_at': '2026-12-14T12:00:00Z',
                'updated_at': '2026-12-14T12:00:00Z',
            },
            {
                'number': 292,
                'title': 'Freies Agent-Issue',
                'user': {'login': 'alice'},
                'assignees': [],
                'labels': [{'name': 'ready-for-agent'}],
                'created_at': '2026-12-01T10:00:00Z',
                'updated_at': '2026-12-01T10:00:00Z',
            },
            {
                'number': 89,
                'title': 'Verwaistes Issue',
                'user': {'login': 'alice'},
                'assignees': [{'login': 'bob'}],
                'labels': [{'name': 'bug'}],
                'created_at': '2026-11-10T10:00:00Z',
                'updated_at': '2026-11-15T10:00:00Z',
            },
            # PRs in /issues werden ignoriert.
            {
                'number': 501,
                'title': 'PR als Issue',
                'pull_request': {},
                'labels': [{'name': 'needs-triage'}],
                'created_at': '2026-12-14T12:00:00Z',
                'updated_at': '2026-12-14T12:00:00Z',
            },
        ]
        fake.closed_issues = [
            {
                'number': 407,
                'title': 'Ask abschaffen',
                'closed_at': '2026-12-14T11:00:00Z',
                'state_reason': 'completed',
            },
        ]
        fake.releases = [
            {'tag_name': 'v0.14.0-nightly.20261213.1', 'prerelease': True, 'draft': False, 'published_at': '2026-12-13T08:00:00Z'},
            {'tag_name': 'v0.13.0', 'prerelease': False, 'draft': False, 'published_at': '2026-12-01T08:00:00Z'},
        ]
        fake.glossary_diff = '+| **Instanzadresse** | Vollständige URL der Moodle-Instanz |'

        with patch.object(ci_bericht, 'run', fake), \
             patch.object(ci_bericht.ci_release, 'unreviewed_core_prs', return_value=['#414']):
            data = ci_bericht.collect_report_data(ci_bericht.OFFICIAL_REPO, days=3, now=NOW)

        self.assertTrue(data['has_activity'])
        self.assertEqual(data['action_needed']['unreviewed_core_prs'], ['#414'])
        self.assertEqual([p['number'] for p in data['action_needed']['ask_prs']], [501, 503])
        self.assertEqual([p['number'] for p in data['action_needed']['third_party_prs']], [502])
        self.assertEqual([i['number'] for i in data['action_needed']['discussions']], [24])
        self.assertEqual([p['number'] for p in data['activity']['merged_prs']], [414])
        self.assertEqual([i['number'] for i in data['activity']['new_issues']], [409])
        self.assertEqual([i['number'] for i in data['activity']['closed_issues']], [407])
        self.assertEqual([i['number'] for i in data['backlog']['needs_triage']], [409])
        self.assertEqual([i['number'] for i in data['backlog']['stale_assigned']], [89])
        self.assertEqual([i['number'] for i in data['backlog']['free_ready_for_agent']], [292])
        self.assertIn('Instanzadresse', data['glossary_diff'])

        md = ci_bericht.render_fallback_markdown(data, fallback_note=True)
        self.assertIn('## 1. Handlungsbedarf zuerst', md)
        self.assertIn('#414', md)
        self.assertIn('## 2. Fachsprache (`GLOSSARY.md`)', md)
        self.assertIn('## 3. Was passiert ist', md)
        self.assertIn('## 4. Backlog-Hygiene', md)
        self.assertIn(data['file_sizes']['line'], md.split('## 1.')[0])

    def test_file_sizes_compare_30_days_and_stress_only_notable_growth(self):
        fake = FakeBackend()
        fake.sizes_before = {'CLAUDE.md': 20000, 'skills/moodle/SKILL.md': 100000}
        fake.sizes_now = {'CLAUDE.md': 22000, 'skills/moodle/SKILL.md': 100000,
                          'skills/moodle/CLAUDE.md': 5000, 'README.md': 3000}
        with patch.object(ci_bericht, 'run', fake):
            quiet = ci_bericht.file_size_report(NOW, fake.head_sha)
            fake.sizes_now['skills/moodle/SKILL.md'] = 120000
            grown = ci_bericht.file_size_report(NOW, fake.head_sha)
        self.assertEqual(quiet['since'], '2026-11-14T18:00:00Z')
        self.assertEqual([f['path'] for f in quiet['files']], ['CLAUDE.md', 'README.md', 'skills/moodle/SKILL.md'])
        self.assertFalse(quiet['notable'])  # 10 % exactly is not noticeable yet
        self.assertIn('README.md 3 kB (ohne Vergleich)', quiet['line'])
        self.assertNotIn('⚠️', quiet['line'])
        self.assertTrue(grown['notable'])
        self.assertIn('**moodle-Skill 120 kB (+20 %)**', grown['line'])
        self.assertIn('Aufteilen: #816', grown['line'])
        self.assertNotIn('#817', grown['line'])

    def test_cli_writes_outputs_and_respects_force(self):
        fake = FakeBackend()
        with tempfile.TemporaryDirectory() as tmp:
            prompt_out = Path(tmp) / 'prompt.md'
            fallback_out = Path(tmp) / 'fallback.md'
            gh_out = Path(tmp) / 'gh_output.txt'
            with patch.object(ci_bericht, 'run', fake), \
                 patch.object(ci_bericht.ci_release, 'unreviewed_core_prs', return_value=[]):
                rc = ci_bericht.main([
                    'collect',
                    '--days', '3',
                    '--prompt-out', str(prompt_out),
                    '--fallback-out', str(fallback_out),
                    '--github-output', str(gh_out),
                    '--now', '2026-12-14T18:00:00Z',
                    '--force',
                ])
            self.assertEqual(rc, 0)
            self.assertTrue(prompt_out.exists())
            self.assertTrue(fallback_out.exists())
            gh_text = gh_out.read_text(encoding='utf-8')
            self.assertIn('has_activity=true', gh_text)
            self.assertIn('period_label=2026-12-11_2026-12-14', gh_text)

    def test_new_open_pr_triggers_activity_and_closed_new_issue_counted(self):
        fake = FakeBackend()
        fake.open_pulls = [
            {
                'number': 510,
                'title': 'Neuer Ask-PR',
                'user': {'login': 'alice'},
                'body': '**Kind: Ask**',
                'draft': False,
                'base': {'ref': 'main'},
                'author_association': 'MEMBER',
                'created_at': '2026-12-14T15:00:00Z',
            },
        ]
        fake.closed_issues = [
            {
                'number': 511,
                'title': 'Kurzlebiges Issue',
                'user': {'login': 'bob'},
                'created_at': '2026-12-13T09:00:00Z',
                'closed_at': '2026-12-14T10:00:00Z',
                'state_reason': 'completed',
            },
        ]
        with patch.object(ci_bericht, 'run', fake), \
             patch.object(ci_bericht.ci_release, 'unreviewed_core_prs', return_value=[]):
            data = ci_bericht.collect_report_data(ci_bericht.OFFICIAL_REPO, days=3, now=NOW)
        self.assertTrue(data['has_activity'])
        self.assertEqual([i['number'] for i in data['activity']['new_issues']], [511])
        self.assertEqual([i['number'] for i in data['activity']['closed_issues']], [511])

    def test_latest_releases_paginates_past_nightlies_to_find_stable(self):
        fake = FakeBackend()
        fake.releases = [
            {'tag_name': f'v0.15.0-nightly.20261201.{i}', 'prerelease': True, 'draft': False, 'published_at': '2026-12-01T00:00:00Z'}
            for i in range(100)
        ]
        fake.releases_page2 = [
            {'tag_name': 'v0.13.0', 'prerelease': False, 'draft': False, 'published_at': '2026-11-20T00:00:00Z'},
        ]
        with patch.object(ci_bericht, 'run', fake):
            rel = ci_bericht.latest_releases(ci_bericht.OFFICIAL_REPO)
        self.assertEqual(rel['nightly']['tag'], 'v0.15.0-nightly.20261201.0')
        self.assertEqual(rel['stable']['tag'], 'v0.13.0')

    def test_send_mail_skips_when_secrets_missing(self):
        with tempfile.TemporaryDirectory() as tmp:
            report = Path(tmp) / 'bericht.md'
            report.write_text('# Bericht\n', encoding='utf-8')
            sent = ci_bericht.send_report_email({}, report, '2026-12-12_2026-12-15')
        self.assertFalse(sent)

    def test_send_mail_uses_starttls_on_587_with_links_and_attachment(self):
        captured = {}

        class FakeSMTP:
            def __init__(self, host, port, timeout=None):
                captured['host'] = host
                captured['port'] = port

            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

            def starttls(self, context=None):
                captured['starttls'] = True

            def login(self, user, password):
                captured['login'] = (user, password)

            def send_message(self, msg):
                captured['msg'] = msg

        with tempfile.TemporaryDirectory() as tmp:
            report = Path(tmp) / 'bericht.md'
            report.write_text('# moocp – Bericht\n\nAlles grün.\n', encoding='utf-8')
            env = {
                'REPORT_SMTP_HOST': 'mail.example.org',
                'REPORT_SMTP_PORT': '587',
                'REPORT_SMTP_USER': 'bot@example.org',
                'REPORT_SMTP_PASS': 'secret',
                'REPORT_MAIL_TO': 'a@example.org, b@example.org',
            }
            with patch.object(ci_bericht.smtplib, 'SMTP', FakeSMTP):
                sent = ci_bericht.send_report_email(
                    env,
                    report,
                    '2026-12-12_2026-12-15',
                    run_url='https://github.com/org/repo/actions/runs/1',
                    artifact_url='https://github.com/org/repo/actions/runs/1/artifacts/2',
                )
        self.assertTrue(sent)
        self.assertTrue(captured.get('starttls'))
        self.assertEqual(captured['login'], ('bot@example.org', 'secret'))
        msg = captured['msg']
        self.assertEqual(msg['From'], 'bot@example.org')
        self.assertEqual(msg['To'], 'a@example.org, b@example.org')
        self.assertIn('artifacts/2', msg.get_body(preferencelist=('plain',)).get_content())
        attachments = list(msg.iter_attachments())
        self.assertEqual(len(attachments), 1)
        self.assertEqual(attachments[0].get_filename(), 'projektbericht-2026-12-12_2026-12-15.md')

    def test_send_mail_uses_smtp_ssl_on_465(self):
        used_ssl = []

        class FakeSMTPSSL:
            def __init__(self, host, port, timeout=None, context=None):
                used_ssl.append((host, port))

            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

            def login(self, user, password):
                pass

            def send_message(self, msg):
                pass

        with tempfile.TemporaryDirectory() as tmp:
            report = Path(tmp) / 'bericht.md'
            report.write_text('# Bericht\n', encoding='utf-8')
            env = {
                'REPORT_SMTP_HOST': 'mail.example.org',
                'REPORT_SMTP_PORT': '465',
                'REPORT_SMTP_USER': 'bot@example.org',
                'REPORT_SMTP_PASS': 'secret',
                'REPORT_MAIL_TO': 'a@example.org',
            }
            with patch.object(ci_bericht.smtplib, 'SMTP_SSL', FakeSMTPSSL):
                sent = ci_bericht.send_report_email(env, report, '2026-12-12_2026-12-15')
        self.assertTrue(sent)
        self.assertEqual(used_ssl, [('mail.example.org', 465)])

    def test_check_report_html_accepts_vorlage(self):
        vorlage = Path(__file__).resolve().parent.parent / 'docs' / 'projektbericht' / 'vorlage.html'
        errors = ci_bericht.check_report_html(vorlage.read_text(encoding='utf-8'))
        self.assertEqual(errors, [])

    def test_check_report_html_rejects_forbidden_constructs(self):
        bad = (
            '<div data-x="1">'
            '<style>.x{}</style>'
            '<button>Klick</button>'
            '<a href="#fehlt" style="display:inline-block;margin:3px">Link</a>'
            '<a href="https://github.com/Moodle-in-Niedersachsene-V/moocp/pull/1">#1</a>'
            '</div>'
        )
        errors = ci_bericht.check_report_html(bad)
        joined = '\n'.join(errors)
        self.assertIn('data-x', joined)
        self.assertIn('<style>', joined)
        self.assertIn('<button>', joined)
        self.assertIn('display:', joined)
        self.assertIn('#fehlt', joined)
        self.assertIn('target="_blank"', joined)

    def test_cli_check_command(self):
        with tempfile.TemporaryDirectory() as tmp:
            ok_file = Path(tmp) / 'ok.html'
            ok_file.write_text('<p id="a"><a href="#a">ok</a></p>', encoding='utf-8')
            self.assertEqual(ci_bericht.main(['check', '--report-file', str(ok_file)]), 0)

            bad_file = Path(tmp) / 'bad.html'
            bad_file.write_text('<p><a href="#missing" style="display: inline-block">x</a></p>', encoding='utf-8')
            self.assertEqual(ci_bericht.main(['check', '--report-file', str(bad_file)]), 1)


if __name__ == '__main__':
    unittest.main()
