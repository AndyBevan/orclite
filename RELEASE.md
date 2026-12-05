# Releasing orclite

The scripts in `eng/release/` check, version and tag a release; pushing the tag starts the release workflow.

1. `pwsh eng/release/pre-release.ps1` checks the repo is ready (changes nothing).
2. `pwsh eng/release/bump.ps1 -Version X.Y.Z` sets the version in every `SKILL.md` and commits "Release vX.Y.Z" (needs a clean working tree; skip it if the skills are already at X.Y.Z). Merge it to `main` and push.
3. `pwsh eng/release/tag.ps1` tags `main`'s HEAD `vX.Y.Z` and pushes the tag. It needs a clean tree, `main` checked out and pushed, and every skill at that version.

Run the **Tests** workflow on GitHub by hand any time; the release runs it too and only creates the release if it passes.
