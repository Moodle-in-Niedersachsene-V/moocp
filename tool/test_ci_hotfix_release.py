"""Hotfix-Veröffentlichung über die CLI, ausschließlich mit simuliertem GitHub."""
import contextlib
import io
import os
import re
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import ci_release
from test_ci_release import FakeGitHub, MAIN_SHA, REPO


class HotfixCliTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        (self.root / 'pubspec.yaml').write_text('version: 0.13.1+2\n')
        self.github = FakeGitHub()
        self.github.release_branches = ['release/0.13']
        self.github.tags['v0.13.1'] = MAIN_SHA
        self.github.compare[(MAIN_SHA, 'main')] = {'status': 'identical'}
        patcher = patch.object(ci_release, 'run', side_effect=self.github)
        patcher.start()
        self.addCleanup(patcher.stop)

    def plan(self, event='workflow_dispatch', tag='v0.13.1', channel='stable'):
        output = self.root / 'output'
        output.unlink(missing_ok=True)
        with contextlib.chdir(self.root), patch.dict(os.environ, {'GITHUB_OUTPUT': str(output)}), \
                contextlib.redirect_stdout(io.StringIO()) as message:
            status = ci_release.main(['plan', '--event', event, '--ref', f'refs/tags/{tag}',
                                      '--repo', REPO, '--sha', MAIN_SHA, '--channel', channel])
        values = dict(line.split('=', 1) for line in output.read_text().splitlines()) if output.exists() else {}
        return status, values, message.getvalue()

    def test_tag_on_main_alone_cannot_publish_hotfix(self):
        status, output, message = self.plan()
        self.assertEqual(status, 1)
        self.assertEqual(output, {})
        self.assertIn('release/0.13', message)

    def test_pushed_hotfix_tag_on_matching_branch_builds_stable_without_nightly_gate(self):
        self.github.compare[(MAIN_SHA, 'release/0.13')] = {'status': 'ahead'}
        status, output, message = self.plan(event='push', channel='')
        self.assertEqual(status, 0, message)
        self.assertEqual((output['publish'], output['channel'], output['prerelease'], output['version']),
                         ('true', 'stable', 'false', '0.13.1'))
        self.assertEqual(output['sha'], MAIN_SHA)
        self.assertEqual(output['nightly_tag'], '')

    def test_old_line_or_untrusted_latest_cannot_replace_current_stable(self):
        self.github.compare[(MAIN_SHA, 'release/0.13')] = {'status': 'identical'}
        for latest in [
            {'tag_name': 'v0.14.0', 'draft': False, 'prerelease': False},
            {'tag_name': 'v0.13.1', 'draft': False, 'prerelease': False},
            {'tag_name': 'v0.13.0-nightly.20261124.1', 'draft': False, 'prerelease': True},
            {'tag_name': 'v0.13.0', 'draft': True, 'prerelease': False},
            {'tag_name': 'v0.13.0'}, None, [], {'tag_name': 13},
        ]:
            with self.subTest(latest=latest):
                self.github.latest = latest
                status, output, message = self.plan(event='push')
                self.assertEqual(status, 1, message)
                self.assertEqual(output, {})
                self.assertIn('stabil', message)
                status, message = self.publish()
                self.assertEqual(status, 1, message)
                self.assertFalse(any(c[:3] == ('gh', 'release', 'create') for c in self.github.commands))

    def test_hotfix_dry_run_checks_latest_but_never_publishes(self):
        self.github.compare[(MAIN_SHA, 'release/0.13')] = {'status': 'identical'}
        args = ['plan', '--event', 'workflow_dispatch', '--ref', 'refs/tags/v0.13.1',
                '--repo', REPO, '--sha', MAIN_SHA, '--channel', 'stable', '--publish', 'false']
        self.github.latest['tag_name'] = 'v0.14.0'
        with contextlib.chdir(self.root), contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(ci_release.main(args), 1)
            self.github.latest['tag_name'] = 'v0.13.0'
            self.assertEqual(ci_release.main(args), 0)
        self.assertFalse(any(c[:3] == ('gh', 'release', 'create') for c in self.github.commands))

    def test_workflow_tag_push_contract_enables_publication_without_dispatch_inputs(self):
        workflow = (Path(__file__).resolve().parents[1] / '.github/workflows/release.yml').read_text()
        triggers = workflow.split('\non:\n', 1)[1].split('\npermissions:', 1)[0]
        self.assertRegex(triggers, r'(?m)^  push:\n    tags: \[\x27v\*\x27\]$')
        self.assertNotRegex(triggers, r'(?m)^  schedule:')
        publish = re.search(r'(?m)^          PUBLISH: (.+)$', workflow).group(1)
        self.assertEqual(publish, "${{ github.event_name == 'push' || (inputs.publish && !inputs.gate_only) }}")

    def test_checks_run_for_each_release_branch_commit_before_tagging(self):
        workflow = (Path(__file__).resolve().parents[1] / '.github/workflows/checks.yml').read_text()
        self.assertRegex(workflow, r"(?m)^  push:\n    branches: \[main, 'release/\*\*'\]$")

    def publish(self):
        assets = self.root / 'assets'
        assets.mkdir(exist_ok=True)
        for name in ['moocp_setup_0.13.1.exe', 'moocp_setup_0.13.1.run',
                     'moocp_0.13.1-x86_64.AppImage', 'moocp_0.13.1_amd64.deb', 'moocp_0.13.1_macos.dmg']:
            (assets / name).write_bytes(b'fake package')
        notes = self.root / 'notes.md'
        notes.write_text('- Fehler behoben.\n')
        with contextlib.chdir(self.root), contextlib.redirect_stdout(io.StringIO()) as message:
            status = ci_release.main(['publish', '--repo', REPO, '--sha', MAIN_SHA, '--channel', 'stable',
                                      '--tag', 'v0.13.1', '--version', '0.13.1', '--dir', str(assets),
                                      '--notes-file', str(notes)])
        return status, message.getvalue()

    def test_hotfix_tag_moved_after_build_cannot_publish_another_commit(self):
        self.github.compare[(MAIN_SHA, 'release/0.13')] = {'status': 'identical'}
        self.github.tags['v0.13.1'] = 'a' * 40
        status, message = self.publish()
        self.assertEqual(status, 1)
        self.assertIn('Commit', message)
        self.assertFalse(any(c[:3] == ('gh', 'release', 'create') for c in self.github.commands))

    def test_hotfix_publishes_all_packages_as_latest_without_nightly_gate(self):
        self.github.compare[(MAIN_SHA, 'release/0.13')] = {'status': 'identical'}
        status, message = self.publish()
        self.assertEqual(status, 0, message)
        command = next(c for c in self.github.commands if c[:3] == ('gh', 'release', 'create'))
        self.assertIn('--latest=true', command)
        self.assertIn('--verify-tag', command)
        self.assertNotIn('--prerelease', command)
        self.assertEqual(sum(arg.endswith(('.exe', '.run', '.AppImage', '.deb', '.dmg')) for arg in command), 5)

    def test_different_release_line_or_unrelated_branch_cannot_publish(self):
        for branch in ['release/0.12', 'release/0.14', 'feature/fix']:
            with self.subTest(branch=branch):
                self.github.compare[(MAIN_SHA, branch)] = {'status': 'identical'}
                status, output, message = self.plan(event='push')
                self.assertEqual(status, 1)
                self.assertEqual(output, {})
                self.assertIn('release/0.13', message)

    def test_tag_version_must_match_source_and_cannot_be_nightly_or_minor(self):
        self.github.compare[(MAIN_SHA, 'release/0.13')] = {'status': 'identical'}
        for tag in ['v0.13.2', 'v0.13.0-nightly.20261124.1', 'v0.13.0']:
            with self.subTest(tag=tag):
                status, output, _ = self.plan(event='push', tag=tag)
                self.assertEqual(status, 1)
                self.assertEqual(output, {})

    def test_red_checks_still_block_hotfix(self):
        self.github.compare[(MAIN_SHA, 'release/0.13')] = {'status': 'identical'}
        self.github.check_runs[MAIN_SHA] = []
        status, output, message = self.plan(event='push')
        self.assertEqual(status, 1)
        self.assertEqual(output, {})
        self.assertIn('flutter test', message)
        self.github.check_runs[MAIN_SHA] = [
            {'id': 1, 'name': name, 'conclusion': 'success'}
            for name in ci_release.REQUIRED_CHECKS
        ]
        status, output, message = self.plan(event='push')
        self.assertEqual(status, 0, message)
        self.assertEqual(output['sha'], MAIN_SHA)
        self.assertEqual(output['publish'], 'true')

    def test_matching_name_must_be_a_branch_not_only_a_tag(self):
        self.github.release_branches = []
        self.github.tags['release/0.13'] = MAIN_SHA
        self.github.compare[(MAIN_SHA, 'release/0.13')] = {'status': 'identical'}
        status, output, message = self.plan(event='push')
        self.assertEqual(status, 1)
        self.assertEqual(output, {})
        self.assertIn('release/0.13', message)


if __name__ == '__main__':
    unittest.main()
