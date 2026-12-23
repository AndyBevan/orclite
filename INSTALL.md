Looking to just tell your agent to figure it out and get going? See the [Quick Start](README.md#quick-start).

# Contents

- [Requirements](#requirements)
- [Install in Two Steps](#install-in-two-steps)
- [Install Options](#install-options)
  - [npx skills](#npx-skills)
  - [Download or Clone](#download-or-clone)
- [After Installing](#after-installing)

# Requirements

The [Quick Start](README.md#quick-start) prompts check all of this for you. You need `git`, the `claude` or `codex` CLI, and the [`backlog`](https://github.com/MrLesk/Backlog.md) CLI, plus one of:

- **PowerShell:** `pwsh` 7.3 or later (Windows, Linux, macOS).
- **bash:** `bash` 3.2 or later and `jq` (Linux, macOS, WSL).

orclite does not install `backlog` for you, and needs version 2.0 or later. Install it with `npm i -g backlog.md` (or `bun add -g backlog.md`, or `brew install backlog-md`); see the [Backlog.md repo](https://github.com/MrLesk/Backlog.md) for more options.

The skills carry both a PowerShell and a bash version of every script, and they behave the same.

# Install in Two Steps

1. In your git repo, install the skills (below, or [Download or Clone](#download-or-clone) for no Node):

   ```
   npx skills add AndyBevan/orclite -a claude-code --copy -y
   ```

2. Then set the repo up, once ([After Installing](#after-installing)). Use `.agents/skills/` instead of `.claude/skills/` if you only use Codex:

   ```
   pwsh .claude/skills/card-wrangler/scripts/setup-repo.ps1
   ```

`wrangle.ps1` and `card-new.ps1` stop with this same instruction if you skip step 2.

# Install Options

## npx skills

In your git repo, install the skills with [`npx skills`](https://github.com/vercel-labs/skills):

```
npx skills add AndyBevan/orclite -a claude-code --copy -y
```

This installs for Claude Code only, into `.claude/skills/`. Name the agent with `-a`: for Codex use `-a codex` (it reads `.agents/skills/`), or give both, `-a claude-code -a codex`.

Don't use the interactive wizard (the command without `-a` and `-y`) for a Claude-only install. It always adds the shared `.agents/skills/` folder, which Codex, Cursor, Copilot and others read, so you end up with two identical copies. If that happens, delete `.agents/`.

Full examples, run in your repo:

```
# Claude Code only
npx skills add AndyBevan/orclite -a claude-code --copy -y

# Codex only
npx skills add AndyBevan/orclite -a codex --copy -y

# Both
npx skills add AndyBevan/orclite -a claude-code -a codex --copy -y
```

To see what is available first, add `--list` and leave off `-y`. To install only some of the skills, add `--skill <name>`.

### Pin a Version

Install from a release tag:

```
npx skills add https://github.com/AndyBevan/orclite/tree/v1.0.0 -a claude-code --copy -y
```

### Update

```
npx skills update -p
```

To stay on a pinned version, run the pinned `add` again with the new tag.

### Remove

```
npx skills remove backlog card-new card-wrangler
```

## Download or Clone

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

# After Installing

Run this in your repo (use `.agents/skills/` if you only use Codex):

```
pwsh .claude/skills/card-wrangler/scripts/setup-repo.ps1
```

With bash instead of PowerShell (and `jq`), run `bash .claude/skills/card-wrangler/scripts/setup-repo.sh`. Add `-Flavor sh` (or `--flavor ps1`
for the sh script) to choose which flavor of the repo's own hook scripts in `.orclite/hooks/` is created.

Then edit `.orclite/config.json` and `.orclite/hooks/post-worktree-create.ps1` for your repo (see [Configuration](docs/configuration.md)), and commit.

To build cards in other repos from this one, see Multiple repos in [Configuration](docs/configuration.md#multiple-repos). Optional - (if you want the orclite workspace create / pre-push-check hooks): run
`setup-repo` in each repo the cards build in, with `-Target <that repo>` (`--target` for the sh script).
