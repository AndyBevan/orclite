# Instructions for agents

## Release notes

Every branch merged into `main` adds a release note: a new file `.changes/unreleased/<card-or-branch>.md` with a line or two saying what changed, written for someone who uses orclite. Commit it on the branch, before merging.

A `pre-push` hook refuses a push to `main` without one. See [RELEASE.md](RELEASE.md).

## Working on the code

See [CONTRIBUTING.md](CONTRIBUTING.md).
