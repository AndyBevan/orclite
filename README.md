# orchestrator-lite

**[Install](INSTALL.md)**

A very light-weight approach to managing agents from cards to increase your velocity. 

Sometimes you want an enterprise grade software factory, integrated with SaaS ticketing systems and cloud infrastructure. Other times you just want some simple light scripts that let you split up work and spin up agents really easily, quickly and cheaply. When you want the latter, you want orchestrator-lite. (If you want a bunch of musicians on a diet, you're in the wrong place.)

Cards in, finished branches out: start a card and a background agent (Claude or Codex) builds it in its own git worktree and branch, while you carry on.

## Requirements

`git`, the [`backlog`](https://github.com/MrLesk/Backlog.md) CLI, and the `claude` or `codex` CLI, plus one of:

- **PowerShell flavour:** `pwsh` 7.3 or later (Windows, Linux, macOS).
- **sh flavour:** `bash` 3.2 or later and `jq` (Linux, macOS, WSL).

The skills carry both flavours of every script, and the two behave the same and are tested by the same suite. Setup
(`setup-repo.ps1 -Flavor ps1|sh`, `setup-repo.sh --flavor sh|ps1`) picks which flavour of the repo's own hook scripts in
`.orchestration/` it creates.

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
