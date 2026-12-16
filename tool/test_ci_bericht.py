"""Unit-Tests für tool/ci_bericht.py mit simulierter GitHub-API und Git-Ausgabe.

Aufruf: python3 tool/test_ci_bericht.py -v
"""
from datetime import datetime, timezone
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import MagicMock, patch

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

    def __call__(self, *args):
        if args[:2] == ('git', 'rev-parse'):
            return self.head_sha + '\n'
        if args[:2] == ('git', 'rev-list'):
            return self.base_sha + '\n'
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

    def test_send_mail_fails_when_host_or_recipient_missing(self):
        for env in ({}, {'REPORT_SMTP_HOST': 'smtp.example.org'},
                    {'REPORT_MAIL_TO': 'a@example.org'}):
            with self.subTest(env=env), self.assertRaisesRegex(ValueError, 'müssen gesetzt sein'):
                ci_bericht.send_report_email(env, 'unused.md', 'test')

    def test_tls_or_authentication_failure_never_sends_mail(self):
        env = {
            'REPORT_SMTP_HOST': 'smtp.example.org',
            'REPORT_SMTP_USER': 'bot@example.org',
            'REPORT_SMTP_PASS': 'secret',
            'REPORT_MAIL_TO': 'a@example.org',
        }
        failures = (
            ('starttls', ci_bericht.ssl.SSLCertVerificationError('Hostname mismatch')),
            ('login', ci_bericht.smtplib.SMTPAuthenticationError(535, b'Invalid credentials')),
        )
        with tempfile.TemporaryDirectory() as tmp:
            report = Path(tmp) / 'bericht.md'
            report.write_text('# Bericht\n', encoding='utf-8')
            for method, error in failures:
                with self.subTest(method=method):
                    smtp = MagicMock()
                    getattr(smtp, method).side_effect = error
                    with patch.object(ci_bericht.smtplib, 'SMTP') as connect:
                        connect.return_value.__enter__.return_value = smtp
                        with self.assertRaises(type(error)):
                            ci_bericht.send_report_email(env, report, 'test')
                    smtp.send_message.assert_not_called()

    def test_partial_recipient_rejection_is_a_failure(self):
        env = {
            'REPORT_SMTP_HOST': 'smtp.example.org',
            'REPORT_SMTP_USER': 'bot@example.org',
            'REPORT_MAIL_TO': 'a@example.org,b@example.org',
        }
        with tempfile.TemporaryDirectory() as tmp:
            report = Path(tmp) / 'bericht.md'
            report.write_text('# Bericht\n', encoding='utf-8')
            for port, transport in (('587', 'SMTP'), ('465', 'SMTP_SSL')):
                with self.subTest(port=port), patch.object(ci_bericht.smtplib, transport) as connect:
                    smtp = connect.return_value.__enter__.return_value
                    smtp.send_message.return_value = {'b@example.org': (550, b'Rejected')}
                    with self.assertRaisesRegex(ci_bericht.smtplib.SMTPException, 'nicht alle Empfänger'):
                        ci_bericht.send_report_email({**env, 'REPORT_SMTP_PORT': port}, report, 'test')

    def test_collector_failure_is_not_reported_as_success(self):
        fake = FakeBackend()
        with patch.object(ci_bericht, 'run', fake), \
             patch.object(ci_bericht.ci_release, 'unreviewed_core_prs', side_effect=RuntimeError('API unavailable')):
            with self.assertRaisesRegex(RuntimeError, 'API unavailable'):
                ci_bericht.collect_report_data(ci_bericht.OFFICIAL_REPO, days=3, now=NOW)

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


if __name__ == '__main__':
    unittest.main()
