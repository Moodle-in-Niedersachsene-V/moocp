# Code Signing Policy

This document describes the code signing policy for **moocp**, an open-source project maintained by **Moodle in Niedersachsen e. V.** under the GNU Affero General Public License v3.0 (AGPLv3).

- **Repository:** <https://github.com/Moodle-in-Niedersachsene-V/moocp>
- **License:** [AGPLv3](LICENSE.md)

## Code Signing Infrastructure

Free code signing is provided by [SignPath.io](https://signpath.io/), with a certificate issued by the [SignPath Foundation](https://signpath.org/).

## Scope

Code signing applies to the official Windows release artifacts of moocp:

- `moocp.exe`
- `moocp-bruecke.exe`
- The Windows NSIS installer (`moocp_setup_<version>.exe`)

All signed binaries and installers are built exclusively from this repository via GitHub Actions on GitHub-hosted runners.

## Team Roles

The following members of **Moodle in Niedersachsen e. V.** are authorized for code signing roles:

- **Committers:** Matthias Grünwald, Tobias Steinmann
- **Reviewers:** Matthias Grünwald, Tobias Steinmann
- **Approvers:** Matthias Grünwald, Tobias Steinmann

All changes to the codebase are reviewed before release, and signing requests are approved by an authorized Approver.

## Privacy Policy

This program will not transfer any information to other networked systems unless specifically requested by the user or the person installing or operating it.
