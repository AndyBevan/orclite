- [Install in two steps](#install-in-two-steps)
- [Install Options](#install-options)
  - [npx skills](#npx-skills)
  - [Download or clone](#download-or-clone)
- [After installing](#after-installing)

# Install in two steps

1. In your git repo, install the skills (below, or [Download or clone](#download-or-clone) for no Node):

   ```
   npx skills add AndyBevan/orchestrator-lite -a claude-code -a codex --copy -y
   ```

2. Then set the repo up, once ([After installing](#after-installing)). Use `.agents/skills/` instead of `.claude/skills/` if you only use Codex:

   ```
   pwsh .claude/skills/slicemaster/scripts/setup-repo.ps1
   ```

`slice.ps1` and `card-new.ps1` stop with this same instruction if you skip step 2.

# Install Options

## npx skills

In your git repo, install the skills with [`npx skills`](https://github.com/vercel-labs/skills) (use one `-a` if you only use one agent):

```
npx skills add AndyBevan/orchestrator-lite -a claude-code -a codex --copy -y
```

To see what is available first, add `--list` and leave off `-y`. To install only some of the skills, add `--skill <name>`.

### Pin a version

Install from a release tag:

```
npx skills add https://github.com/AndyBevan/orchestrator-lite/tree/v1.0.0 -a claude-code -a codex --copy -y
```

### Update

```
npx skills update -p
```

To stay on a pinned version, run the pinned `add` again with the new tag.

### Remove

```
npx skills remove backlog card-new slicemaster
```

## Download or clone

For no Node: download a release (or clone the repo), then copy its `skills/` folders into your repo's `.claude/skills/` and/or `.agents/skills/`.

PowerShell:

```
New-Item -ItemType Directory -Force .claude/skills | Out-Null
Copy-Item <path-to-download>/skills/* .claude/skills -Recurse
```

macOS / Linux:

```
mkdir -p .claude/skills && cp -R <path-to-download>/skills/* .claude/skills/
```

To update, copy the new release over the old folders.

# After installing

Run this in your repo (use `.agents/skills/` if you only use Codex):

```
pwsh .claude/skills/slicemaster/scripts/setup-repo.ps1
```

With bash instead of PowerShell (and `jq`), run `bash .claude/skills/slicemaster/scripts/setup-repo.sh`. Add `-Flavor sh` (or `--flavor ps1`
for the sh script) to choose which flavour of the repo's own hook scripts in `.orchestration/` is created.

Then edit `.orchestration/orchestration-config.json` and `post-worktree-create.ps1` for your repo (see Configuration in the [README](README.md)), and commit.

TODO: a setup wizard, and installing from a private repo.
