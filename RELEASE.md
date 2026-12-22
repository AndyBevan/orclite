# Releasing orclite

The scripts in `eng/release/` check, version and tag a release; pushing the tag starts the release workflow.

1. `pwsh eng/release/pre-release.ps1` checks the repo is ready (changes nothing).
2. `pwsh eng/release/bump.ps1 -Version X.Y.Z` sets the version in every `SKILL.md`, moves the notes in `.changes/unreleased/` to `.changes/vX.Y.Z/` and commits "Release vX.Y.Z" (needs a clean working tree). Merge it to `main` and push.
3. `pwsh eng/release/tag.ps1` tags `main`'s HEAD `vX.Y.Z` and pushes the tag. It needs a clean tree, `main` checked out and pushed, and every skill at that version.

The release body is the notes in `.changes/vX.Y.Z/`. Each branch adds its note, a line or two, as `.changes/unreleased/<card-or-branch>.md`; a `pre-push` hook refuses a push to `main` without one (turn it on once per clone: `pwsh eng/hooks/hooks-install.ps1`).

Run the **Tests** workflow on GitHub by hand any time; the release runs it too and only creates the release if it passes.
