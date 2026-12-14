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
        self.glossary_diff = ''
        self.head_sha = 'a' * 40

    def __call__(self, *args):
        if args[:2] == ('git', 'rev-parse'):
            return self.head_sha + '\n'
        if args[:2] == ('git', 'log'):
            return self.glossary_diff
        if args[:2] == ('gh', 'api'):
            path = args[2]
            if 'pulls?state=open' in path:
                return json.dumps(self.open_pulls if 'page=1' in path else [])
            if 'pulls?state=closed' in path:
                return json.dumps(self.closed_pulls if 'page=1' in path else [])
            if 'issues?state=open' in path:
                return json.dumps(self.open_issues if 'page=1' in path else [])
            if 'issues?state=closed' in path:
                return json.dumps(self.closed_issues if 'page=1' in path else [])
            if '/releases?' in path:
                return json.dumps(self.releases)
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


if __name__ == '__main__':
    unittest.main()
