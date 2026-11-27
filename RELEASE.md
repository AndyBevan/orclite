# Releasing orclite

The scripts in `eng/release/` check, version and tag a release; pushing the tag starts the release workflow.

1. `pwsh eng/release/pre-release.ps1` checks the repo is ready (changes nothing).
2. `pwsh eng/release/bump.ps1 -Version X.Y.Z` sets the version in every `SKILL.md` and commits "Release vX.Y.Z" (needs a clean working tree).
3. `pwsh eng/release/tag.ps1` tags that commit `vX.Y.Z` and pushes the tag.
