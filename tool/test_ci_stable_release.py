"""Stabile Freigabe über die Release-CLI, mit GitHub/Git als Außengrenze."""
import base64
import contextlib
import io
import json
import os
from urllib.parse import parse_qs, urlsplit
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import ci_release
from test_ci_release import FakeGitHub, MAIN_SHA, OLD_SHA, REPO, env

TAG = 'v0.13.0-nightly.20261101.1'


class StableGitHub(FakeGitHub):
    def __init__(self):
        super().__init__()
        self.add_nightly(TAG, OLD_SHA)
        self.releases[0]['published_at'] = '2026-11-01T00:00:00Z'
        self.releases[0]['target_commitish'] = OLD_SHA
        self.compare[(OLD_SHA, 'main')] = {'status': 'ahead'}
        self.issues = []
        self.source_version = "0.15.0"
        self.main_pushes = 1
        self.approvals = [{"state": "approved", "user": {"login": "other-maintainer"},
                           "environments": [{"name": "stable"}]}]
        self.pulls = []
        self.environment = {'protection_rules': [{'type': 'required_reviewers',
                            'prevent_self_review': True, 'reviewers': [{'type': 'User', 'reviewer': {'id': 42}}]}]}

    def __call__(self, *args):
        if args[:4] == ('gh', 'api', '--method', 'POST'):
            self.commands.append(args)
            fields = dict(arg.split('=', 1) for arg in args if arg.startswith(('ref=', 'sha=')))
            self.tags[fields['ref'].removeprefix('refs/tags/')] = fields['sha']
            return '{}'
        return super().__call__(*args)

    def api(self, path):
        if '/actions/runs?head_sha=' in path:
            return json.dumps({'total_count': self.main_pushes})
        if '/contents/pubspec.yaml?ref=' in path:
            return json.dumps({'content': base64.b64encode(f'version: {self.source_version}+1'.encode()).decode()})
        if path.endswith('/approvals'):
            return json.dumps(self.approvals)
        if path.endswith('/environments/stable'):
            return json.dumps(self.environment)
        page = int(parse_qs(urlsplit(path).query).get('page', ['1'])[0])
        if '/issues?' in path:
            return json.dumps(self.issues[(page - 1) * 100:page * 100])
        if '/pulls?' in path:
            base = parse_qs(urlsplit(path).query).get('base', [None])[0]
            pulls = [pr for pr in self.pulls if base is None or pr.get('base', {}).get('ref', 'main') == base]
            return json.dumps(pulls[(page - 1) * 100:page * 100])
        return super().api(path)


class StableFixture(unittest.TestCase):
    def setUp(self):
        self.github = StableGitHub()
        patcher = patch.object(ci_release, 'run', side_effect=self.github)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.pubspec = Path(self.temp.name) / 'pubspec.yaml'
        # main ist schon weiter; nur die gewählte Nightly bestimmt die Version.
        self.pubspec.write_text('version: 0.14.0+1\n')

    def plan(self, **values):
        return ci_release.plan(env(channel='stable', nightly_tag=TAG, **values),
                               '20261115', self.pubspec)


class StablePlanTest(StableFixture):
    def test_gate_only_checks_candidate_without_build_or_publication(self):
        result = self.plan(publish=False, gate_only=True)
        self.assertEqual((result['build'], result['publish'], result['sha']), ('false', 'false', OLD_SHA))

    def test_missing_environment_approval_or_allowed_self_review_refuses(self):
        for rules in [[], [{'type': 'required_reviewers', 'prevent_self_review': False, 'reviewers': [{}]}],
                      [{'type': 'required_reviewers', 'prevent_self_review': True, 'reviewers': []}]]:
            self.github.environment = {'protection_rules': rules}
            with self.subTest(rules=rules), self.assertRaisesRegex(ci_release.ReleaseError, 'stable.*Selbstfreigabe'):
                self.plan()

    def test_selected_source_must_carry_the_nightly_base_version(self):
        with contextlib.chdir(self.temp.name), contextlib.redirect_stdout(io.StringIO()) as output:
            self.assertEqual(ci_release.main(['check-source', '--base-version', '0.13.0']), 1)
        self.assertIn('pubspec', output.getvalue())

    def test_cli_writes_exact_commit_and_gate_only_outputs(self):
        output = Path(self.temp.name) / 'output'
        with contextlib.chdir(self.temp.name), patch.dict(os.environ, {'GITHUB_OUTPUT': str(output)}), \
                contextlib.redirect_stdout(io.StringIO()):
            status = ci_release.main(['plan', '--event', 'workflow_dispatch', '--ref', 'refs/heads/main',
                                      '--repo', REPO, '--sha', MAIN_SHA, '--channel', 'stable',
                                      '--nightly-tag', TAG, '--gate-only', 'true', '--date', '20261115'])
        self.assertEqual(status, 0)
        self.assertIn(f'sha={OLD_SHA}', output.read_text().splitlines())
        self.assertIn('build=false', output.read_text().splitlines())
        self.assertIn('publish=false', output.read_text().splitlines())

    def test_young_candidate_cli_fails_without_emitting_a_build_plan(self):
        output = Path(self.temp.name) / 'output'
        with contextlib.chdir(self.temp.name), patch.dict(os.environ, {'GITHUB_OUTPUT': str(output)}), \
                contextlib.redirect_stdout(io.StringIO()) as message:
            status = ci_release.main(['plan', '--event', 'workflow_dispatch', '--ref', 'refs/heads/main',
                                      '--repo', REPO, '--sha', MAIN_SHA, '--channel', 'stable',
                                      '--nightly-tag', TAG, '--date', '20261114'])
        self.assertEqual(status, 1)
        self.assertIn('14 Tage', message.getvalue())
        self.assertFalse(output.exists())

    def test_all_issue_pages_are_checked(self):
        self.github.issues = [{'number': i, 'body': 'v0.13.0-nightly.20261102.1'} for i in range(100)]
        self.github.issues.append({'number': 501, 'body': TAG})
        with self.assertRaisesRegex(ci_release.ReleaseError, '#501'):
            self.plan()

    def test_unpublished_draft_or_stable_candidate_is_refused(self):
        for releases in [[], [dict(self.github.releases[0], draft=True)],
                         [dict(self.github.releases[0], prerelease=False)]]:
            self.github.releases = releases
            with self.subTest(releases=releases), self.assertRaisesRegex(ci_release.ReleaseError, 'veröffentlichte Nightly'):
                self.plan()

    def test_selected_published_nightly_builds_its_exact_commit_and_version(self):
        result = self.plan()
        self.assertEqual((result['sha'], result['version'], result['tag'], result['publish']),
                         (OLD_SHA, '0.13.0', 'v0.13.0', 'true'))

    def test_tag_moved_before_planning_cannot_inherit_publication_age(self):
        self.github.tags[TAG] = MAIN_SHA
        self.github.compare[(MAIN_SHA, 'main')] = {'status': 'identical'}
        with self.assertRaisesRegex(ci_release.ReleaseError, 'Commit.*Veröffentlichung'):
            self.plan()

    def test_absent_or_ambiguous_publication_commit_refuses(self):
        for target in [None, '', 'main', 'a' * 12, [OLD_SHA], OLD_SHA + ' ']:
            with self.subTest(target=target):
                self.github.releases[0]['target_commitish'] = target
                with self.assertRaisesRegex(ci_release.ReleaseError, 'Veröffentlichungscommit.*fehlt.*eindeutig'):
                    self.plan()

    def test_young_nightly_refuses_before_building(self):
        self.github.releases[0]['published_at'] = '2026-11-01T00:00:01Z'
        with self.assertRaisesRegex(ci_release.ReleaseError, '14 Tage'):
            self.plan()
        self.assertFalse(any(c[:3] == ('gh', 'release', 'create') for c in self.github.commands))

    def test_open_bug_on_candidate_or_earlier_or_unknown_nightly_blocks(self):
        for body in ['### moocp version\n\n0.13.0.20261101.1+1',
                     'v0.12.0-nightly.20261001.1', 'no version supplied']:
            self.github.issues = [{'number': 71, 'body': body}]
            with self.subTest(body=body), self.assertRaisesRegex(ci_release.ReleaseError, '#71'):
                self.plan()

    def test_bug_only_in_later_nightly_does_not_block(self):
        self.github.issues = [{'number': 72, 'body': 'v0.13.0-nightly.20261102.1'}]
        self.assertEqual(self.plan()['publish'], 'true')

    def test_missing_post_reviews_do_not_block_stable(self):
        self.github.pulls = [
            {'number': 11, 'merged_at': '2020-01-01', 'merge_commit_sha': OLD_SHA, 'labels': []},
            {'number': 12, 'merged_at': '2026-10-02', 'merge_commit_sha': MAIN_SHA, 'labels': []},
            {'number': 13, 'merged_at': None, 'merge_commit_sha': OLD_SHA, 'labels': []},
            {'number': 14, 'merged_at': '2026-10-01', 'merge_commit_sha': OLD_SHA, 'labels': [],
             'base': {'ref': 'integration/release-channels'}},
        ]
        self.assertEqual(self.plan()['publish'], 'true')

    def test_candidate_off_main_is_rejected(self):
        self.github.compare.clear()
        with self.assertRaisesRegex(ci_release.ReleaseError, 'main'):
            self.plan()

    def test_promotion_dry_run_checks_gates_and_package_dry_run_does_not(self):
        self.github.issues = [{'number': 71, 'body': ''}]
        with self.assertRaisesRegex(ci_release.ReleaseError, '#71'):
            self.plan(publish=False)
        result = ci_release.plan(env(channel='stable', publish=False), '20261115', self.pubspec)
        self.assertEqual((result['publish'], result['sha']), ('false', MAIN_SHA))

    def test_promotion_dry_run_also_requires_green_checks(self):
        self.github.check_runs[OLD_SHA] = []
        with self.assertRaisesRegex(ci_release.ReleaseError, 'flutter test'):
            self.plan(publish=False)

    def test_minor_release_cannot_bypass_gate_with_precreated_stable_tag(self):
        self.pubspec.write_text('version: 0.13.0+1\n')
        self.github.compare[(MAIN_SHA, 'main')] = {'status': 'identical'}
        with self.assertRaisesRegex(ci_release.ReleaseError, 'Nightly'):
            ci_release.plan(env(channel='stable', ref='refs/tags/v0.13.0'), '20261115', self.pubspec)


class StablePublishTest(StableFixture):
    def promote(self, sha=OLD_SHA):
        root = Path(self.temp.name)
        assets = root / 'assets'
        assets.mkdir(exist_ok=True)
        for name in ci_release.expected_files('0.13.0'):
            (assets / name).write_bytes(b'package')
        notes = root / 'notes.md'
        notes.write_text('- Neu: Beispiel.\n')
        with contextlib.chdir(root):
            return ci_release.publish(REPO, sha, 'stable', 'v0.13.0', '0.13.0', notes, assets,
                                      nightly_tag=TAG)

    def test_promoted_release_tags_exact_commit_and_is_latest_with_all_packages(self):
        self.promote()
        command = next(c for c in self.github.commands if c[:3] == ('gh', 'release', 'create'))
        self.assertIn('--latest=true', command)
        self.assertIn('--verify-tag', command)
        self.assertNotIn('--prerelease', command)
        self.assertEqual(self.github.tags['v0.13.0'], OLD_SHA)
        self.assertEqual(sum(1 for arg in command if arg.endswith(('.exe', '.run', '.AppImage', '.deb', '.dmg'))), 5)

    def test_gate_is_checked_again_after_wait_without_any_mutation_on_failure(self):
        self.github.issues = [{'number': 71, 'body': ''}]
        with self.assertRaisesRegex(ci_release.ReleaseError, '#71'):
            self.promote()
        self.assertNotIn('v0.13.0', self.github.tags)
        self.assertFalse(any(c[:3] == ('gh', 'release', 'create') for c in self.github.commands))

    def test_moved_nightly_or_existing_stable_tag_on_other_commit_refuses(self):
        with self.assertRaisesRegex(ci_release.ReleaseError, 'Commit'):
            self.promote(sha=MAIN_SHA)
        self.github.tags['v0.13.0'] = MAIN_SHA
        with self.assertRaisesRegex(ci_release.ReleaseError, 'Tag'):
            self.promote()


class DirectStableTest(StableFixture):
    def setUp(self):
        super().setUp()
        self.github.releases = []
        self.github.compare[(MAIN_SHA, 'main')] = {'status': 'identical'}
        self.values = dict(channel='stable', stable_exception=True,
                           stable_sha=MAIN_SHA, exception_reason='Gemeinsam geprüfter Stand')

    def direct_plan(self, **overrides):
        return ci_release.plan(env(**(self.values | overrides)), '20261115', self.pubspec)

    def test_direct_main_needs_no_nightly_and_uses_source_version(self):
        result = self.direct_plan()
        self.assertEqual((result['sha'], result['version'], result['tag'], result['publish']),
                         (MAIN_SHA, '0.15.0', 'v0.15.0', 'true'))
        self.assertEqual(self.direct_plan(gate_only=True)['build'], 'false')
        self.assertEqual(self.direct_plan(publish=False)['publish'], 'false')
        self.github.add_nightly('v0.15.0-nightly.20261115.1', OLD_SHA)
        self.assertEqual(self.direct_plan()['version'], '0.15.0')

    def test_cli_preserves_exception_sha_reason_and_summary(self):
        output = Path(self.temp.name) / 'output'
        summary = Path(self.temp.name) / 'summary'
        with contextlib.chdir(self.temp.name), patch.dict(os.environ, {
                'GITHUB_OUTPUT': str(output), 'GITHUB_STEP_SUMMARY': str(summary)}), \
                contextlib.redirect_stdout(io.StringIO()):
            status = ci_release.main(['plan', '--event', 'workflow_dispatch', '--ref', 'refs/heads/main',
                                      '--repo', REPO, '--sha', OLD_SHA, '--channel', 'stable',
                                      '--stable-exception', 'true', '--stable-sha', MAIN_SHA,
                                      '--exception-reason', self.values['exception_reason'],
                                      '--gate-only', 'true'])
        self.assertEqual(status, 0)
        self.assertIn(f'sha={MAIN_SHA}', output.read_text().splitlines())
        self.assertIn('stable_exception=true', output.read_text().splitlines())
        self.assertIn('build=false', output.read_text().splitlines())
        self.assertIn(self.values['exception_reason'], summary.read_text())
        self.assertIn(MAIN_SHA, summary.read_text())
        self.assertIn('Zielversion: `0.15.0` · Tag: `v0.15.0`', summary.read_text())

    def test_exception_refuses_current_or_older_version_and_untrusted_latest(self):
        for latest in [
                {'tag_name': 'v0.15.0', 'draft': False, 'prerelease': False},
                {'tag_name': 'v0.16.0', 'draft': False, 'prerelease': False},
                None, {}, {'tag_name': 'invalid', 'draft': False, 'prerelease': False},
                {'tag_name': 'v0.13.0', 'draft': True, 'prerelease': False},
                {'tag_name': 'v0.13.0', 'draft': False, 'prerelease': True},
                {'tag_name': 'v0.13.0'}]:
            with self.subTest(latest=latest):
                self.github.latest = latest
                with self.assertRaises(ci_release.ReleaseError):
                    self.direct_plan()

    def test_publish_rechecks_latest_before_creating_a_tag(self):
        self.direct_plan()
        self.github.latest['tag_name'] = 'v0.16.0'
        with self.assertRaisesRegex(ci_release.ReleaseError, 'neuer als'):
            self.direct_publish()
        self.assertNotIn('v0.15.0', self.github.tags)
        self.assertFalse(any(c[:3] == ('gh', 'release', 'create') for c in self.github.commands))

    def test_merged_pr_head_with_green_checks_cannot_replace_a_main_push(self):
        self.github.compare[(MAIN_SHA, 'main')] = {'status': 'ahead'}
        self.github.main_pushes = 0
        with self.assertRaisesRegex(ci_release.ReleaseError, 'gepushter Stand von main'):
            self.direct_plan()

    def test_partial_or_ambiguous_exception_is_refused(self):
        for overrides in [dict(stable_exception=False), dict(exception_reason=' '),
                          dict(exception_reason='first\nsecond'), dict(stable_sha='main'),
                          dict(stable_sha=MAIN_SHA[:12]), dict(nightly_tag=TAG),
                          dict(ref='refs/heads/feature'), dict(channel='nightly'),
                          dict(event='push'), dict(repo='example/fork')]:
            with self.subTest(overrides=overrides), self.assertRaises(ci_release.ReleaseError):
                self.direct_plan(**overrides)

    def test_exception_keeps_main_bug_checks_and_environment_gates(self):
        self.github.compare.clear()
        with self.assertRaisesRegex(ci_release.ReleaseError, 'main'):
            self.direct_plan()
        self.github.compare[(MAIN_SHA, 'main')] = {'status': 'identical'}
        self.github.issues = [{'number': 71, 'body': TAG}]
        with self.assertRaisesRegex(ci_release.ReleaseError, '#71'):
            self.direct_plan()
        self.github.issues = []
        self.github.check_runs[MAIN_SHA] = []
        with self.assertRaisesRegex(ci_release.ReleaseError, 'Prüfungen'):
            self.direct_plan(publish=False)
        self.github.check_runs.clear()
        self.github.environment = {'protection_rules': []}
        with self.assertRaisesRegex(ci_release.ReleaseError, 'Selbstfreigabe'):
            self.direct_plan()

    def direct_publish(self, triggering_actor="initiator"):
        root = Path(self.temp.name)
        self.pubspec.write_text('version: 0.15.0+1\n')
        assets = root / 'assets'
        assets.mkdir(exist_ok=True)
        for name in ci_release.expected_files('0.15.0'):
            (assets / name).write_bytes(b'package')
        notes = root / 'notes.md'
        notes.write_text('- Neu: Beispiel.\n')
        with contextlib.chdir(root), patch.dict(os.environ, {'GITHUB_RUN_ID': '123',
                'GITHUB_ACTOR': 'initiator', 'GITHUB_TRIGGERING_ACTOR': triggering_actor,
                'GITHUB_STEP_SUMMARY': str(root / 'summary')}):
            ci_release.publish(REPO, MAIN_SHA, 'stable', 'v0.15.0', '0.15.0', notes, assets,
                               stable_exception=True, exception_reason=self.values['exception_reason'])
        return notes.read_text()

    def test_publish_records_reason_commit_approval_and_run_before_tagging(self):
        notes = self.direct_publish()
        for evidence in [MAIN_SHA, 'Gemeinsam geprüfter Stand', '@initiator',
                         '@other-maintainer', '/actions/runs/123']:
            self.assertIn(evidence, notes)
            self.assertIn(evidence, (Path(self.temp.name) / 'summary').read_text())
        self.assertEqual(self.github.tags['v0.15.0'], MAIN_SHA)
        self.assertTrue(any(c[:3] == ('gh', 'release', 'create') for c in self.github.commands))

    def test_other_maintainer_can_retry_failed_publish_without_losing_their_approval(self):
        self.assertIn('@other-maintainer', self.direct_publish(triggering_actor='other-maintainer'))
        self.assertEqual(self.github.tags['v0.15.0'], MAIN_SHA)

    def test_publish_rechecks_new_bug_failed_checks_and_approval_without_tagging(self):
        for failure in ['bug', 'checks', 'self', 'missing', 'wrong-environment']:
            with self.subTest(failure=failure):
                self.direct_plan()
                if failure == 'bug':
                    self.github.issues = [{'number': 71, 'body': ''}]
                elif failure == 'checks':
                    self.github.check_runs[MAIN_SHA] = []
                elif failure == 'self':
                    self.github.approvals[0]['user']['login'] = 'initiator'
                elif failure == 'missing':
                    self.github.approvals = []
                else:
                    self.github.approvals[0]['environments'] = [{'name': 'other'}]
                with self.assertRaises(ci_release.ReleaseError):
                    self.direct_publish()
                self.assertNotIn('v0.15.0', self.github.tags)
                self.assertFalse(any(c[:3] == ('gh', 'release', 'create') for c in self.github.commands))
                self.github.issues = []
                self.github.check_runs.clear()
                self.github.approvals = [{'state': 'approved', 'user': {'login': 'other-maintainer'},
                                          'environments': [{'name': 'stable'}]}]


class BumpTest(unittest.TestCase):
    def test_retry_validates_fetched_main_before_opening_issue(self):
        for current in ['0.14.0', '0.15.0', '0.13.1', '0.12.0']:
            with self.subTest(current=current):
                commands = []

                def github_git(*args):
                    commands.append(args)
                    if args[:3] == ('gh', 'issue', 'list'):
                        return '[]'
                    if args[:2] == ('git', 'ls-remote'):
                        return MAIN_SHA + '\trefs/heads/release/bump-0.14.0\n'
                    if args[:3] == ('git', 'fetch', 'origin'):
                        return ''
                    if args[:2] == ('git', 'show'):
                        return f'version: {current}+1\n'
                    if args[:3] == ('gh', 'issue', 'create'):
                        return 'https://github.com/example/moocp/issues/42'
                    raise AssertionError(args)

                with patch.object(ci_release, 'run', side_effect=github_git):
                    if current in ['0.14.0', '0.15.0']:
                        self.assertIn('kein Versions-PR nötig', ci_release.open_bump_pr(REPO, '0.13.0'))
                    else:
                        with self.assertRaisesRegex(ci_release.ReleaseError, 'main trägt.*erwartet war'):
                            ci_release.open_bump_pr(REPO, '0.13.0')
                self.assertFalse(any(c[:3] == ('gh', 'issue', 'create') or
                                     c[:2] in [('git', 'push'), ('git', 'commit'), ('git', 'switch')]
                                     for c in commands))

    def test_existing_open_issue_is_reused(self):
        commands = []
        title = 'Nach Stable 0.13.0: PR für 0.14.0 öffnen'

        def github_git(*args):
            commands.append(args)
            if args[:3] == ('gh', 'issue', 'list'):
                return json.dumps([{'url': 'https://github.com/example/moocp/issues/7', 'title': title}])
            if args[:3] == ('git', 'fetch', 'origin'):
                return ''
            if args[:2] == ('git', 'show'):
                return 'version: 0.13.0+25\n'
            raise AssertionError(args)

        with patch.object(ci_release, 'run', side_effect=github_git):
            self.assertTrue(ci_release.open_bump_pr(REPO, '0.13.0').endswith('/issues/7'))
        self.assertFalse(any(c[:3] == ('gh', 'issue', 'create') for c in commands))

    def test_next_minor_uses_numeric_components_and_resets_patch(self):
        self.assertEqual(ci_release.next_minor('0.9.4'), '0.10.0')
        self.assertEqual(ci_release.next_minor('2.99.0'), '2.100.0')

    def test_retry_after_branch_push_opens_issue_without_rewriting_branch(self):
        commands = []

        def github_git(*args):
            commands.append(args)
            if args[:3] == ('gh', 'issue', 'list'):
                return '[]'
            if args[:2] == ('git', 'ls-remote'):
                return MAIN_SHA + '\trefs/heads/release/bump-0.14.0\n'
            if args[:3] == ('git', 'fetch', 'origin'):
                return ''
            if args[:2] == ('git', 'show'):
                return 'version: 0.13.0+25\n'
            if args[:3] == ('gh', 'issue', 'create'):
                return 'https://github.com/example/moocp/issues/42'
            raise AssertionError(args)

        with patch.object(ci_release, 'run', side_effect=github_git):
            self.assertTrue(ci_release.open_bump_pr(REPO, '0.13.0').endswith('/42'))
        self.assertFalse(any(c[:2] in [('git', 'push'), ('git', 'commit'), ('git', 'switch')]
                             for c in commands))

    def test_release_pushes_next_minor_branch_from_current_main_and_opens_issue(self):
        commands = []

        def github_git(*args):
            commands.append(args)
            if args[:3] == ('gh', 'issue', 'list'):
                return '[]'
            if args[:3] == ('gh', 'issue', 'create'):
                return 'https://github.com/example/moocp/issues/42'
            if args[:2] == ('git', 'show'):
                return 'name: moocp\nversion: 0.13.0+25\n# main work\n'
            return ''

        with tempfile.TemporaryDirectory() as temp, contextlib.chdir(temp), \
                patch.object(ci_release, 'run', side_effect=github_git):
            Path('pubspec.yaml').write_text('name: moocp\nversion: 0.13.0+25\n# main work\n')
            Path('CHANGELOG.md').write_text('# Changelog\n\n## 0.13.0\n- Nach der Nightly ergänzt.\n')
            url = ci_release.open_bump_pr(REPO, '0.13.0')
            self.assertEqual(Path('pubspec.yaml').read_text(), 'name: moocp\nversion: 0.14.0+1\n# main work\n')
            self.assertEqual(Path('CHANGELOG.md').read_text(),
                             '# Changelog\n\n## 0.14.0\n\n## 0.13.0\n- Nach der Nightly ergänzt.\n')
            # Der PR besteht die Prüfung am echten Changelog ohne Handarbeit.
            self.assertTrue(ci_release.has_changelog_heading('0.14.0', 'CHANGELOG.md'))
            self.assertTrue(url.endswith('/42'))
        create = next(c for c in commands if c[:3] == ('gh', 'issue', 'create'))
        self.assertIn('Nach Stable 0.13.0: PR für 0.14.0 öffnen', create)
        self.assertIn('compare/main...release/bump-0.14.0', create[create.index('--body') + 1])
        self.assertFalse(any(c[:3] == ('gh', 'pr', 'create') for c in commands))
        push = next(c for c in commands if c[:2] == ('git', 'push'))
        self.assertIn('HEAD:release/bump-0.14.0', push)
        self.assertNotIn('--force', push)
        self.assertIn(('git', 'switch', '--create', 'release/bump-0.14.0', 'FETCH_HEAD'), commands)


if __name__ == '__main__':
    unittest.main()
