# orclite

**[Install](INSTALL.md)**

A very light-weight approach to managing agents from cards to increase your velocity. 

Sometimes you want an enterprise grade software factory, integrated with SaaS ticketing systems and cloud infrastructure. Other times you just want some simple light scripts that let you split up work and spin up agents really easily, quickly and cheaply. When you want the latter, you want orclite ("orc" is short for orchestrator). (If you want a bunch of musicians on a diet, you're in the wrong place.)

Cards in, finished branches out: start a card and a background agent (Claude or Codex) builds it in its own git worktree and branch, while you carry on.

## Key components

Three skills do the work:

1. **`card-new`**: write a card.
2. **`backlog`**: keep cards in [Backlog.md](https://github.com/MrLesk/Backlog.md) and manage them.
3. **`card-wrangler`**: start an agent on a card in an isolated git worktree, running your repo's own setup script first.

## How it works

You describe a piece of work to give an agent as a card. `card-wrangler` runs the card as a background worker in its own git worktree and branch.

Cards are Backlog.md tasks. "start CARD-7" makes a worktree and branch, runs your setup script, and launches an agent with the card and a standard prompt. You can `attach`, read the `logs`, `stop` or `resume` it. When it is merged, `done` removes the worktree, branch and session.

## Requirements

`git`, the [`backlog`](https://github.com/MrLesk/Backlog.md) CLI, and the `claude` or `codex` CLI, plus one of:

- **PowerShell flavor:** `pwsh` 7.3 or later (Windows, Linux, macOS).
- **sh flavor:** `bash` 3.2 or later and `jq` (Linux, macOS, WSL).

The skills carry both flavors of every script, and the two behave the same and are tested by the same suite. Setup
(`setup-repo.ps1 -Flavor ps1|sh`, `setup-repo.sh --flavor sh|ps1`) picks which flavor of the repo's own hook scripts in
`.orclite/` it creates.

## Quick start

For the install options in full, see [INSTALL.md](INSTALL.md). Or just paste this into a new agent session in your repo:

<!-- setup-prompt:start -->
````text
Set up orclite in this git repo.

1. Ask me which agent I use: Claude Code, Codex, or both.
2. Install the skills: `npx skills add AndyBevan/orclite -a claude-code --copy -y`. For Codex use `-a codex` instead, and for both give both flags.
3. Run `pwsh .claude/skills/card-wrangler/scripts/setup-repo.ps1`. For Codex only, the path starts `.agents/skills/` instead.
4. Configure `.orclite/config.json`:
   - Ask me for the repo's conventions file, AGENTS.md or CLAUDE.md, and set `conventionsFile` to it.
   - Ask me for the mode and set `mode` to it:
     - MINIMAL: the worker builds the card and reports back when done (no merge or scripts executed on complete).
     - FULL_AUTO_LOCAL: the worker also runs the checks (pre-push-check) and a code review, then merges to the main branch and pushes.
     - NOREPORT: the worker builds the card and finishes without sending a report.
5. Set up `.orclite/hooks/post-worktree-create.ps1`:
   - Ask me whether a new worktree needs setup, such as copying a .env or installing dependencies.
   - If it does, add that to the file.
6. Tell me what you did.
````
<!-- setup-prompt:end -->

Then, in your agent session:

1. Make a card: ask Claude "create a card for X" (the `card-new` skill).
2. Start a worker on it: tell Claude "start an agent on CARD-001".
3. When the card is merged, clean up: `wrangle.ps1 done CARD-001` removes the worktree, branch and session.

## Configuration

Your repo's settings live in `.orclite/config.json`:

| Key | Meaning |
|---|---|
| `tasksDir` | Where the card files are (`backlog/tasks`). |
| `agent` | `claude` (default) or `codex`. |
| `mode` | `MINIMAL` (report back only), `FULL_AUTO_LOCAL` (also run checks, merge and push) or `NOREPORT`. |
| `worktree.baseDir` | Where worktrees go, e.g. `../{repo}.worktrees`. |
| `worktree.manager` | What makes the worktrees: `git-scripts` (default, plain git with orclite's scripts) or `worktrunk` (the Worktrunk tool, with its hook in `.config/wt.toml`). |
