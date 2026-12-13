<p align="center">
  <img src="docs/images/orclite-can-transparent.png" alt="orclite" width="200">
</p>

# orclite

A very light-weight approach to managing agents from cards to increase your velocity. 

**Looking to just tell your agent to figure it out and get going?**  See the [Quick Start](#quick-start).

Sometimes you want an enterprise grade software factory, integrated with SaaS ticketing systems and cloud infrastructure. Other times you just want some simple light scripts that let you split up work and spin up agents really easily, quickly and cheaply. When you want the latter, you want orclite ("orc" is short for orchestrator). (If you want a bunch of musicians on a diet, you're in the wrong place.)

Cards in, finished branches out: start a card and a background agent (Claude or Codex) builds it in its own git worktree and branch, while you carry on.

<p align="center">
  <img src="docs/images/orclite-demo.gif" alt="Terminal demo: create a card, start an agent on it, and the finished branch comes back" width="800">
</p>

## How It Works

You describe a piece of work to give an agent as a card. `card-wrangler` runs the card as a background worker in its own git worktree and branch.

Cards are Backlog.md tasks. "start CARD-7" makes a worktree and branch, runs your setup script, and launches an agent with the card and a standard prompt. You can `attach`, read the `logs`, `stop` or `resume` it. When it is merged, `done` removes the worktree, branch and session.

## What It Looks Like

1. You ask your agent for a card:

   ```text
   > create a card to add retry to scan runs
   ```

   It writes a card file in `backlog/tasks/`, something like this:

   ```markdown
   CARD-001: Add retry to scan runs

   Intent: scan runs fail on a flaky network and have to be restarted by hand.
   Scope: retry a failed scan up to 3 times, with a short backoff. Out of scope: other commands.
   Acceptance: a failing scan is retried 3 times; the repo checks pass.
   ```

2. You start a worker on it, and carry on with something else. It builds the card in its own worktree and branch, then reports DONE:

   ```text
   > start an agent on CARD-001
   ```

3. After you merge, you clean up the worktree, branch and session:

   ```text
   wrangle.ps1 done CARD-001
   ```

## Key Components

Three skills do the work:

1. **`card-new`**: write a card.
2. **`backlog`**: keep cards in [Backlog.md](https://github.com/MrLesk/Backlog.md) and manage them.
3. **`card-wrangler`**: start an agent on a card in an isolated git worktree, running your repo's own setup script first.

## Why orclite

orclite gives you the useful parts of running agents on cards (worktrees, setup, prompts, reports, cleanup) without making you hand-build them or adopt a heavy platform.

## Quick Start

Paste one of these into a new agent session in your repo. For the install options in full, and what you need first, see [INSTALL.md](INSTALL.md).

### Windows

<!-- setup-prompt:start -->
````text
Set up orclite in this git repo.

1. Check that `git`, `pwsh` (7.3 or later) and the `backlog` CLI are installed. If `backlog` is missing, offer to install it with `npm i -g backlog.md` (other options: https://github.com/MrLesk/Backlog.md) and wait for my yes. Tell me about anything else that is missing.
2. Ask me which agent I use: Claude Code, Codex, or both.
3. Install the skills: `npx skills add AndyBevan/orclite -a claude-code --copy -y`. For Codex use `-a codex` instead, and for both give both flags.
4. Run `pwsh .claude/skills/card-wrangler/scripts/setup-repo.ps1`. For Codex only, the path starts `.agents/skills/` instead.
5. Configure `.orclite/config.json`:
   - Ask me for the repo's conventions file, AGENTS.md or CLAUDE.md, and set `conventionsFile` to it.
   - Ask me for the workflow mode and set `workflowMode` to it:
     - MINIMAL: the worker builds the card and reports back when done (no merge or scripts executed on complete).
     - FULL_AUTO_LOCAL: the worker also runs the checks (pre-push-check) and a code review, then merges to the main branch and pushes.
     - NOREPORT: the worker builds the card and finishes without sending a report.
6. Set up `.orclite/hooks/post-worktree-create.ps1`:
   - Ask me whether a new worktree needs setup, such as copying a .env or installing dependencies.
   - If it does, add that to the file.
7. Tell me what you did.
````
<!-- setup-prompt:end -->

### Mac / Linux

<!-- setup-prompt-unix:start -->
````text
Set up orclite in this git repo.

1. Check that `git`, `bash` (3.2 or later), `jq` and the `backlog` CLI are installed. If `backlog` is missing, offer to install it with `npm i -g backlog.md` (or `bun add -g backlog.md`, or `brew install backlog-md`; more at https://github.com/MrLesk/Backlog.md) and wait for my yes. Tell me about anything else that is missing.
2. Ask me which agent I use: Claude Code, Codex, or both.
3. Install the skills: `npx skills add AndyBevan/orclite -a claude-code --copy -y`. For Codex use `-a codex` instead, and for both give both flags.
4. Run `bash .claude/skills/card-wrangler/scripts/setup-repo.sh`. For Codex only, the path starts `.agents/skills/` instead.
5. Configure `.orclite/config.json`:
   - Ask me for the repo's conventions file, AGENTS.md or CLAUDE.md, and set `conventionsFile` to it.
   - Ask me for the workflow mode and set `workflowMode` to it:
     - MINIMAL: the worker builds the card and reports back when done (no merge or scripts executed on complete).
     - FULL_AUTO_LOCAL: the worker also runs the checks (pre-push-check) and a code review, then merges to the main branch and pushes.
     - NOREPORT: the worker builds the card and finishes without sending a report.
6. Set up `.orclite/hooks/post-worktree-create.sh`:
   - Ask me whether a new worktree needs setup, such as copying a .env or installing dependencies.
   - If it does, add that to the file.
7. Tell me what you did.
````
<!-- setup-prompt-unix:end -->

Then, in your agent session:

1. Make a card: ask Claude "create a card for X" (the `card-new` skill).
2. Start a worker on it: tell Claude "start an agent on CARD-001".
3. When the card is merged, clean up: `wrangle.ps1 done CARD-001` (`wrangle.sh` on Mac / Linux) removes the worktree, branch and session.

## Configuration

Settings, the worker's prompt and multi-repo setup are in [docs/configuration.md](docs/configuration.md).

## Safety

- **Full permissions**

  Workers run with full permissions (Claude with `--dangerously-skip-permissions`, Codex with `--dangerously-bypass-approvals-and-sandbox`). To make them more restrictive, change the launch flags in `wrangle-claude` / `wrangle-codex` (in the skill's `scripts/`) and allow what the worker needs in your agent's own permission settings.
- **Full auto merges to main**

  `FULL_AUTO_LOCAL` merges to the main branch and pushes after the worker has run a code review and fixed the findings. It is designed for small personal projects that have no formal pull request process yet; normal branch protection on your remote still applies and will reject the push.
- **Cards are instructions**

  A card is passed to an unsupervised worker as its instructions, so only let people you trust create or edit cards.
