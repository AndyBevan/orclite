Looking to just tell your agent to figure it out and get going? See the [Quick start](README.md#quick-start).

# Contents

- [Requirements](#requirements)
- [Install in two steps](#install-in-two-steps)
- [Install Options](#install-options)
  - [npx skills](#npx-skills)
    - [Over SSH](#over-ssh-private-repo-or-no-https-login)
  - [Download or clone](#download-or-clone)
- [After installing](#after-installing)

# Requirements

The [Quick start](README.md#quick-start) prompts check all of this for you. You need `git`, the `claude` or `codex` CLI, and the [`backlog`](https://github.com/MrLesk/Backlog.md) CLI, plus one of:

- **PowerShell:** `pwsh` 7.3 or later (Windows, Linux, macOS).
- **bash:** `bash` 3.2 or later and `jq` (Linux, macOS, WSL).

orclite does not install `backlog` for you. Install it with `npm i -g backlog.md` (or `bun add -g backlog.md`, or `brew install backlog-md`); see the [Backlog.md repo](https://github.com/MrLesk/Backlog.md) for more options.

The skills carry both a PowerShell and a bash version of every script, and they behave the same.

# Install in two steps

1. In your git repo, install the skills (below, or [Download or clone](#download-or-clone) for no Node):

   ```
   npx skills add AndyBevan/orclite -a claude-code --copy -y
   ```

2. Then set the repo up, once ([After installing](#after-installing)). Use `.agents/skills/` instead of `.claude/skills/` if you only use Codex:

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

### Over SSH (private repo, or no HTTPS login)

`owner/repo` clones over HTTPS, which can pop up a Git Credential Manager login. Use the SSH URL instead:

```
npx skills add git@github.com:AndyBevan/orclite.git -a claude-code --copy -y
```

`npx skills` clones into a temp folder, so it does not see a per-folder SSH key set with `core.sshCommand` (for example through an `includeIf` in your `.gitconfig`). It fails with `Permission denied (publickey)`. Pass the key through for this one command by reading it from the repo you are in.

PowerShell (the variable lasts only for this window):

```
$env:GIT_SSH_COMMAND = git config core.sshCommand
npx skills add git@github.com:AndyBevan/orclite.git -a claude-code --copy -y
```

bash:

```
GIT_SSH_COMMAND="$(git config core.sshCommand)" npx skills add git@github.com:AndyBevan/orclite.git -a claude-code --copy -y
```

If you have no `core.sshCommand`, set `GIT_SSH_COMMAND` to `ssh -i <path-to-your-key>` instead.

To see what is available first, add `--list` and leave off `-y`. To install only some of the skills, add `--skill <name>`.

### Pin a version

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
pwsh .claude/skills/card-wrangler/scripts/setup-repo.ps1
```

With bash instead of PowerShell (and `jq`), run `bash .claude/skills/card-wrangler/scripts/setup-repo.sh`. Add `-Flavor sh` (or `--flavor ps1`
for the sh script) to choose which flavor of the repo's own hook scripts in `.orclite/hooks/` is created.

Then edit `.orclite/config.json` and `.orclite/hooks/post-worktree-create.ps1` for your repo (see [Configuration](docs/configuration.md)), and commit.

To build cards in other repos from this one, see Multiple repos in [Configuration](docs/configuration.md#multiple-repos). Each repo the cards build in needs the same
`setup-repo` run, with `-Target <that repo>` (`--target` for the sh script), before a worker will start in it.
