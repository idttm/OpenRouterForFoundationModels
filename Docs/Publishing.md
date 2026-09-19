# Publishing

This repository publishes the `OpenRouterForFoundationModels` Swift package.

## Public repository rule

Publish only package source, public tests, examples, licenses, and documentation useful to consumers or contributors. Do not commit or publish credentials, local agent instructions, orchestration or harness tooling, prompts, internal review/audit records, machine-specific configuration, or execution logs. Keep such material outside Git tracking and covered by ignore rules.

Before every push, review the exact staged diff and filenames. Ignore rules do not untrack files already committed. Before a release, inspect the tagged tree and release notes as well; do not attach private logs or archives.

## Release checklist

1. Update the changelog and package version strings.
2. Run the offline package tests and relevant platform/demo builds described in [Testing.md](Testing.md).
3. Review the public diff for secrets and private operational material. Run `python3 .github/scripts/check_publication.py --staged` before committing and `python3 .github/scripts/check_publication.py --history` before pushing.
4. Push the reviewed commit and check CI.
5. Create an annotated SemVer tag and publish a GitHub Release from that tag.
6. Verify that a fresh SwiftPM consumer resolves and builds the published version.

Keep live tests opt-in. Release notes must distinguish SDK builds, simulator/device execution, and actual provider calls. Do not claim verification that was not performed.

Normally published tags are immutable. Any necessary history correction must be explicitly authorized, preserve unrelated changes, and be communicated to consumers. A fresh version is the preferred upgrade target after a history correction.
