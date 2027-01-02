# Contributing to moocp

How we work on moocp. For architecture, building and testing see the developer handbook in the [README](README.md) (part 4, in German). Decisions about the program itself are recorded as ADRs in `docs/adr/`; this file covers how we collaborate.

Issues and pull requests may be written in German or English. Commits, branch names, and labels stay in English. The README, the changelog, and all texts shown in the app stay German, because the users are German teachers.

The daily project report follows the shared [report instructions](docs/projektbericht/auftrag.md) and [HTML template](docs/projektbericht/vorlage.html). Contributors can propose changes there through issues and pull requests; only scheduling, access and the forum destination are configured on the executing maintainer’s machine.

## Principles

- An issue is assigned before anyone works on it, people and AI tools alike: assign it to yourself first, and never start on an issue assigned to someone else without talking to them and changing the assignment. This is how we avoid doing the same work twice.
- One shared repository, no forks. Everyone with write access works on short-lived branches.
- `main` is protected: changes only via pull request (PR), never a force-push, never a rewrite of history.
- Everyone can start and build their own things without asking first. Most changes are reviewed after the merge (see [Review and merge](#review-and-merge)); testers on the nightly channel do the rest.
- Work is split by feature, never by platform. There are no `windows` or `macos` branches. A platform is described with labels and in the issue.

## Contributing or building a plugin

There are two ways to add something, and both are welcome:

- **Contribute to moocp.** If a feature belongs in moocp itself, open an issue here. Once accepted, it is part of moocp, covered by its guarantees, and discussed here like everything else.
- **Build a plugin.** If you want to develop independently, build a plugin in your own project, with its own repository, issues and releases. You do not need to ask first. The plugin interface is described in the README (part 4); an interactive element that hands in an assignment follows [docs/plugins/abgabe-aus-elementen.md](docs/plugins/abgabe-aus-elementen.md).

A plugin is the responsibility of its own project. This repository, its issues and its pull requests therefore contain nothing about a particular plugin and nothing about features that only a plugin has. Questions and requests about the plugin interface itself belong here, described by what the interface has to do in general, not by one use case.

### Developing plugins in test mode

For end-to-end runs without clicks, moocp has a test mode that also covers plugins within narrow limits. It exists only in a debug build started with `--dart-define=MOOCP_TESTBETRIEB=true` and only for an instance profile explicitly bound to a test course (`MOOCP_TESTZUGANG_PROFILE`, see `docs/agents/testing.md`); the installed app never has it. For a plugin under development, start moocp from source, for example `flutter run -d windows --dart-define=MOOCP_TESTBETRIEB=true -a --plugin-entwicklung -a <plugin folder>`, with the key in `MOOCP_PLUGIN_SCHLUESSEL` as usual.

- Built-in tools called by the plugin follow the existing test-mode rules (own hidden ZZ probes in bound test courses).
- A write to an additional address is approved automatically only inside a run (`/v1/moodle/lauf/beginnen`) whose course is a bound test course and whose course and activity the address matches; everywhere else the approval dialog shows.
- Prepared answers for the plugin's dialogs go into `plugin-dialoge.json` next to the test profile's access file, matched by plugin short name, dialog kind and title. Without a matching answer the dialog shows.
- Never automatic: the consent to a plugin, the dialog of a development plugin, interface and update dialogs, `/v1/freigabe`, and everything that asks on every level. The name check is unchanged.

Every automatic step is in the log and in the answer. Details and the file format are in the README (part 4, "Plugins im Testbetrieb").

## Issues

- Every piece of work starts as an issue. Small obvious fixes may go straight to a PR.
- Use the issue templates. State which systems are affected: *confirmed* (you tried it), *suspected* or *unknown*.
- Do not put real instance addresses, school names, course numbers or personal data in issues or PRs (the repository is public).

### Labels

| Group | Labels |
|---|---|
| Triage | `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix` |
| Kind | `bug`, `enhancement`, `refactoring`, `documentation`, `question` |
| Platform | `os:windows`, `os:macos`, `os:linux`, `os:all`, `os:unclear` |
| Area | `skills` (mainly changes the text of the skills in `skills/`, no new tool) |
| Release | `nightly` (found in or about a nightly), `post-reviewed` (PR reviewed after its merge), `kern` (PR touches core files; for visibility only, set automatically in the `Checks` run for PRs from this repository and manually for fork PRs) |

A platform label is set by the person who knows. With `os:unclear` also set `needs-info`; whoever reproduces or fails to reproduce the problem on another system comments and corrects the label. For a given system, the person who tested on it has the last word.

`skills` marks issues that bring knowledge into the skills rather than change the app: they are worked on in `skills/` (`skills/CLAUDE.md`), need no build and no platform test, and so carry no platform label. Kind and triage state are set as usual. If a new or changed tool is needed as well, it is an app issue, and the skill part is a sub-item of it.

## Branches

Create a branch from an up-to-date `main`, named `<kind>/<issue-number>-<short-slug>`:

`fix/42-backup-no-user-data`, `feat/17-linux-bridge`, `docs/contributing`, `chore/…`, `refactor/…`.

- One issue, one branch, one PR. A PR contains one complete feature or fix, so nobody needs three PRs to understand one change.
- Size is a guideline, not a rule. Up to roughly 2000 changed lines is normal; beyond that ask whether the change can be sliced. Slices should be mergeable on their own, and unfinished work is simply not wired in yet.
- Only if a feature cannot be sliced, use an integration branch `feat/<name>`. Sub-PRs target that branch, and one final PR goes to `main`. Sub-branches exist only below an integration branch. Merge `main` into it regularly.
- Keep your branch current by merging `main` into it. Never rebase commits you have already pushed.
- Delete the branch after the merge. Release branches `release/x.y` are the exception: they stay (see [Hotfixes](#hotfixes)).

## Pull requests

- The title says what changes for the user or the maintainer; it ends up in the history.
- The description says what and why, links the issue (`Closes #42`) and names what you tested and on which system.
- If a conversation would be easier than comments, say so in the PR ("a call might help").
- User-visible changes get one line under the upcoming version in `CHANGELOG.md` (German, see [docs/agents/documentation.md](docs/agents/documentation.md)).
- Run `flutter analyze` and the test files your change affects before opening the PR. The full `flutter test` runs in the `Checks` workflow on the PR; both checks must be green before the merge.

## Review and merge

We follow **Ship / Show / Ask** (Rouan Wilsenach, martinfowler.com), with Ask kept for hotfixes and rule changes. moocp stores almost nothing besides the password, so nearly every change can be taken back; maintainers may merge Ask PRs themselves and request urgent post-review. Say the kind in the description.

| Kind | When | Review |
|---|---|---|
| **Show** (default) | everything except Ask and Ship | Merge it yourself once `flutter analyze` and `flutter test` are green. The other maintainer reviews it afterwards and sets the label `post-reviewed`. Findings become a follow-up issue or PR. |
| **Ask** | every hotfix (it reaches stable users without a nightly in between); every change to the collaboration rules (`CONTRIBUTING.md`, `.github/CODEOWNERS`, `CLAUDE.md`, `AGENTS.md`, `docs/agents/`) | Either maintainer may merge after the required technical checks pass, without prior agreement from the other. The other maintainer urgently reviews afterwards and sets `post-reviewed`. The daily project report highlights pending Ask reviews in red in the cockpit, grouped by the maintainer who must review, with direct links to each diff. Reviewers discuss concerns or arrange a revert or follow-up PR. |
| **Ship** | typos and wording only | none |

- **When in doubt, ask first.** If a change might need a discussion before it reaches `main` (a new principle, something the other one is working on), ask the other maintainer before merging; if it is urgent, call. A PR from someone outside the maintainers needs the agreement of one maintainer before it is merged.
- **One line never moves:** no change loosens the block on personal data reaching the AI (A1 in `CLAUDE.md`). Blocks must not make the app unusable either: where the app asks (the privacy warning, E36), the teacher decides. Any new endpoint with incidental personal data at the Moodle boundary requires the proof in E3 (source check and test-course measurement) and an Ask review.
- **Core files** are listed in `.github/CODEOWNERS`: the blocklist and allowlist (`sperrliste.dart`, `positivliste/`, `moodle_zugang.dart` and `moodle_zugang/`, `browserliste.dart`), secret form fields (`geheimfelder.dart`), interactive elements (`elemente.dart`), approvals (`freigabe.dart`), credentials (`anmeldedaten.dart`, `anmeldung.dart`), installer and update (`installer/`, `lib/installer/`, `lib/update/`), the main tests of each of them, and the release workflow (`.github/`, `tool/ci_release.py`). A PR touching one is merged like any other and gets the label `kern` automatically in the `Checks` run for visibility only when its branch belongs to this repository. For fork PRs, a maintainer sets the label manually. Missing `post-reviewed` means the change has not yet had a second human review. The project report keeps these core PRs visible as information for investigating failures; they do not block nightly or stable releases.
- One issue, one PR. Small PRs can be reviewed one by one after the merge; a PR collecting several issues turns that into one huge review.
- Every PR except Ship gets at least one AI review before it is merged. It runs locally in the reviewer's own tool, not in GitHub Actions (the runners are too scarce). A human decides what to take from it and still looks at the whole change.
- Record each AI review as a PR comment that starts with this line:

  `AI review: <skill or method> · <model> · effort <level> · <tool> · head <short SHA>`

  for example `AI review: /code-review · Claude Opus 5.5 · effort medium · Claude Code · head 1fbee32`. Name model and effort as the session shows them; if it does not show them, write the provider with "model unknown" and "effort unknown" (`OpenAI Codex, model unknown`), never a guess. Below the line come the findings and what was done with each. A further review should use another provider than the implementing model and the earlier reviews, so that it is an independent check.
- For every finding, whether from an AI review or a person, first describe the case: how it can happen in a real course and what the damage would be. If it can realistically happen, fix it. If it practically never does, do not add code for it; note in the issue or pull request that the limitation is known and accepted. Findings about personal data, data loss or a false `verified: true` are weighed by their damage, not by their frequency alone. The same applies to tests: flag redundant, duplicate, or low-value tests that violate [docs/agents/testing.md](docs/agents/testing.md) („Was automatisierte Tests prüfen“) rather than keeping them for coverage.
- A change that a previous stable release could not read back (settings, profiles, stored files) is a mandatory review point: users must always be able to return to stable.
- Post-reviews remain useful and are recorded with `post-reviewed`, but have no release deadline and never gate nightly or stable releases. Review core PRs first when there is a reason to investigate.
- Merge method: **merge commit** by default, so every single commit stays traceable. **Squash** only if the history of the branch is messy. **No rebase merge.** A PR can be traced on GitHub even after its branch is deleted.
- If one of us is away for a longer time, the other carries on and leaves a short note in the affected issue or PR about what changed in the meantime.

## Communication

- Decisions are made in the issue or PR, with an `@` mention so the other one is notified. Set the other maintainer as reviewer.
- Fundamental questions are discussed by phone or mail first, and the result is written down in the issue, a PR or an ADR.
- GitHub Discussions are off. We switch them on if discussions get too big for issues.
- A periodic project report (action needed, `GLOSSARY.md` changes, merged PRs, issues, backlog hygiene) runs via the GitHub Actions workflow **Projektbericht** (`.github/workflows/projektbericht.yml`) every three days and on demand; read it in the run's job summary or download the `projektbericht.md` artifact.

## Releases

There are two channels. The decision and its reasons are ADR E39 (`docs/adr/0039-release-kanaele.md`), the commands are in the README (part 4, "Veröffentlichen").

### Nightly

A nightly is the current state of `main`. GitHub Actions builds and publishes it only when a maintainer starts the release workflow by hand ("Run workflow"); any maintainer may do so alone, at any time, which is also how a tested fix reaches testers quickly. There is no schedule: whatever reaches testers, someone decided to ship. The name does not mean it comes every night. The tag is `v<upcoming version>-nightly.<YYYYMMDD>.<n>`, the release is marked as a pre-release, and its text is the section of the upcoming version in `CHANGELOG.md`. `main` always carries the next minor version in `pubspec.yaml`. Patch versions are kept for hotfixes.

### Who changes the version number

| You want | Way | Version on `main` |
|---|---|---|
| A fix reaches testers quickly | merge the fix, start a [nightly](#nightly) | unchanged |
| A fix reaches stable users | merge it to `main`, then a [hotfix](#hotfixes) on `release/x.y`, which gets `x.y.1` | unchanged |
| A new stable version | promote a nightly or jointly approve the documented exception ([Stable](#stable)) | the release workflow opens the PR that raises it |

A request for a "bugfix release" means one of the first two rows. Skipping a minor version is a deliberate decision in a PR of its own and goes to the next `x.y.0`. The number in `pubspec.yaml` only takes effect when a release is built from it, so it is checked there: the release workflow does not publish a nightly of a patch version, because it could never become stable.

Testers report problems with the issue template for nightlies; such issues get the label `nightly`.

### Stable

Normally, a maintainer selects a published nightly (not necessarily the latest) in a manual release run on `main`; the workflow creates the stable tag on exactly its commit (README part 4, "Veröffentlichen"). Before this regular stable release:

- the nightly has been out for at least 14 days,
- no open issue with `nightly` and `bug` affects it or an earlier nightly,
- the other maintainer approves the `stable` environment, confirming they used that nightly long enough.

The workflow checks the tag, the version and green checks, then waits for the approval in the environment `stable`; the age and open nightly bugs are checked automatically, and the other maintainer confirms their experience before approving. As a documented exception, both maintainers may jointly approve a tested full commit SHA from `main` directly as a stable minor release, without a prior nightly or minimum waiting period. The initiating maintainer must explicitly select the exception and provide its reason and full SHA. Green technical checks and the bug gate remain mandatory: every open issue with both `nightly` and `bug` blocks this direct path. The other maintainer must approve that specific SHA and reason in the `stable` environment; self-approval stays disabled. The workflow rechecks the gates before publishing and records the reason, SHA, initiator, approving maintainer and run in the release and run summary.

A version such as `0.15.0` can first be a nightly and later become stable from the same or a newer tested `main` commit; a newer commit needs its own regular nightly qualification or the joint exception. On both paths, the workflow creates the release and opens a PR to move `main` to the next minor version.

### Hotfixes

A hotfix fixes the current stable release without shipping the new features already on `main`. The trick is a release branch that only exists once it is needed:

```
main           A ── B ── C ── F′ ── D     F′ = the fix, lands here first
               │
               └── tag v0.13.0
release/0.13   A ── F                     F = F′ cherry-picked → tag v0.13.1
```

1. Fix the bug on `main` with a normal PR (F′). The next nightly has it.
2. If `release/0.13` does not exist yet, create it from the stable tag: `git switch -c release/0.13 v0.13.0`, push it.
3. On a branch from `release/0.13`, cherry-pick only the fix: `git cherry-pick -x <commit of F′>`. `-x` notes the original commit in the message. Because a fix is small, conflicts are rare; if there is one, resolve it like a merge conflict. If the release branch has no `.github/workflows/checks.yml` yet (it was cut before the checks existed), cherry-pick the commit that added it first; otherwise the checks never run on the PR. Open the PR against `release/0.13` (kind Ask), bump the patch version in `pubspec.yaml` and add the `CHANGELOG.md` line.
4. After the merge, wait for green `flutter analyze` and `flutter test` checks on the exact merged commit pushed to `release/0.13` (PR checks alone are insufficient), then tag that commit `v0.13.1` and push the tag. The tag push starts the release workflow automatically; the tagged commit must belong to the matching `release/0.13` branch and carry `0.13.1` in `pubspec.yaml`. The release branch must contain the release workflow and controller with hotfix support; for an older stable branch, cherry-pick those prerequisites through the same Ask PR before tagging. All five packages and the version’s changelog section are published as a normal latest release after approval in the `stable` environment. No nightly age or bug gate: the fix was already tested on `main`. A manual run on the tag with channel `stable` and an empty `nightly_tag` is also supported. Hotfixes do not open a next-minor version PR.

Stable users get 0.13.1. Nightly users already have the fix and are not offered it, because 0.13.1 is lower than 0.14.0-nightly. A release branch is never merged back into `main`; the next hotfix of the same version continues on it.

### Repository settings

These settings carry the rules; change them only after agreeing with the other maintainer:

- `main`: PR required, required approvals 0, review from code owners not required, no force-push, no deletion. The checks `flutter analyze` and `flutter test` (job names of the `Checks` workflow, which runs on Linux for every PR and every push to `main`) are not enforced by GitHub, on purpose: the rule is still to merge only when both are green, but in an emergency a maintainer can merge a red PR and fix the cause afterwards. The release workflow looks the two jobs up by name (`tool/ci_release.py`) and publishes nothing from a commit where they are not green; rename a job only together with it.
- `release/*`: same as `main`, including required approvals 0; urgent Ask post-review applies to hotfixes too.
- Environment `stable`: required reviewer is the other maintainer; the person who started the run cannot approve it.
- Workflows: `Checks` (`flutter analyze`, `flutter test`) runs automatically on every PR and every push to `main`, Linux only. Builds and tests on Windows and macOS run only on request or in the release workflow (a nightly builds all three platforms when `main` has new commits), never otherwise (their runners are scarce and slow): `python3 tool/ci_bau.py <platforms>` from a branch, the commit markers `[ci:linux]`, `[ci:windows]`, `[ci:macos]`, or "Run workflow" with `platform` and `task`. Details in the README (part 4, "Prüfen und Bauen mit GitHub Actions"). Workflows use pinned major versions of actions and `permissions: contents: read`; there are two exceptions. `Quellenprüfung` may write issues: every year on August 1 it opens one that lists the official sources of the school type skills to be checked ([E53](docs/adr/0053-skills-nach-bundesland-und-schulform.md)); a maintainer takes it and closes it once every source is checked. The `kern label` job in `Checks` may write labels for PRs from this repository and checks out the PR base commit. Only repository writers can supply these PR branches; the checkout itself is not a security boundary. Fork PRs use manual labels.
