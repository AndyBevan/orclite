# orchestrator-lite

A very light-weight approach to managing agents from cards to increase your velocity. 

Sometimes you want an enterprise grade software factory, integrated with SaaS ticketing systems and cloud infrastructure. Other times you just want some simple light scripts that let you split up work and spin up agents really easily, quickly and cheaply. When you want the latter, you want orchestrator-lite. (If you want a bunch of musicians on a diet, you're in the wrong place.)

Cards in, finished branches out: start a card and a background agent (Claude or Codex) builds it in its own git worktree and branch, while you carry on.

## Requirements

`pwsh` 7.3 or later, `git`, the [`backlog`](https://github.com/MrLesk/Backlog.md) CLI, and the `claude` or `codex` CLI.

## Install

In your git repo:

1. Install the skills with [`npx skills`](https://github.com/vercel-labs/skills) (drop an `-a` if you only use one agent; `--copy` makes real folders instead of symlinks):

   ```
   npx skills add AndyBevan/orchestrator-lite -a claude-code -a codex --copy -y
   ```

   This puts `backlog`, `card-new` and `slicemaster` in `.claude/skills/` and `.agents/skills/`, and writes `skills-lock.json`.
2. Set the repo up (use `.agents/skills/` instead if you only use Codex):

   ```
   pwsh .claude/skills/slicemaster/scripts/init.ps1
   ```

   This creates `.orchestration/` (config, a worktree setup hook, a pre-push check) and sets up Backlog.md with `card` ids.
3. Edit `.orchestration/orchestration-config.json` and `post-worktree-create.ps1` for your repo (see Configuration), then commit.

TODO: updating and removing the skills, and installing from a private repo.

## Quick start

TODO

## How it works

Cards are [Backlog.md](https://github.com/MrLesk/Backlog.md) tasks. "start CARD-7" makes a worktree and branch, runs your setup script, and launches an agent with the card and a standard prompt. You can `attach`, read the `logs`, `stop` or `resume` it. When it is merged, `done` removes the worktree, branch and session. Three skills do the work: `backlog` (read and update cards), `card-new` (create one) and `slicemaster` (run the workers).

## Configuration

Your repo's settings live in `.orchestration/orchestration-config.json`:

| Key | Meaning |
|---|---|
| `tasksDir` | Where the card files are (`backlog/tasks`). |
| `agent` | `claude` (default) or `codex`. |
| `mode` | `MINIMAL` (report back only), `FULL_AUTO_LOCAL` (also run checks, merge and push) or `NOREPORT`. |
| `worktree.baseDir` | Where worktrees go, e.g. `../{repo}.worktrees`. |
