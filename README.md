<p align="center">
  <img src="docs/images/orclite-can-transparent.png" alt="orclite" width="200">
</p>

# orclite

A very light-weight approach to managing agents from cards to increase your velocity. 

**Looking to just tell your agent to figure it out and get going?**  See the [Quick start](#quick-start).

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

## Quick start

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

Your repo's settings live in `.orclite/config.json`:

| Key | Meaning |
|---|---|
| `tasksDir` | Where the card files are (`backlog/tasks`). |
| `mainBranch` | The branch `done` and `clean` check a worker's branch is merged into, and that `FULL_AUTO_LOCAL` workers merge to (default `main`). |
| `conventionsFile` | The file the worker is told to read and follow, `AGENTS.md` or `CLAUDE.md`. |
| `agent` | `claude` (default) or `codex`. |
| `defaultWorkerModel` | Claude only. The model for a worker whose card has no `model-<name>` label. |
| `workflowMode` | `MINIMAL` (report back only), `FULL_AUTO_LOCAL` (also run checks, merge and push) or `NOREPORT`. |
| `worktree.baseDir` | Where worktrees go, e.g. `../{repo}.worktrees`. |
| `worktree.branchPrefix` | Prefix for a worker's branch name, e.g. `worktree-`. |
| `protectedBranches` | Branch name patterns `wrangle-clean-remote` never deletes. |
| `worktree.manager` | What makes the worktrees: `git-scripts` (default, plain git with orclite's scripts) or `worktrunk` (the Worktrunk tool, with its hook in `.config/wt.toml`). |
| `enableMultiRepo` | `false` (default). When `true`, a card can name another repo to build in (see Multiple repos below); needs `repos.root`. |
| `repos.root` | With `enableMultiRepo`: the folder holding `repos/` (the clones) and `workspaces/` (the worktrees), e.g. `~/orclite`. |
| `repos.catalog` | Optional. The catalog file in `.orclite/`, default `repos.json`. |

## The worker's prompt

The prompt a worker is given is put together from files in the skill's `kickoff/` folder, one per choice:

1. `KICKOFF.md`: the task, the same for every worker.
2. `KICKOFF_CARD_LOCAL.md` or `KICKOFF_CARD_MULTI_REPO.md`: where the card lives and how the worker updates it (the second is used when the card builds in another repo).
3. `KICKOFF_WORKFLOW_<workflowMode>.md`: how far the worker goes and how it reports, from `workflowMode`.
4. `.orclite/KICKOFF_CUSTOM.md`, if you add one: your own text, added at the end.

So `enableMultiRepo` and `workflowMode` can be set independently.

## Multiple repos

By default a card and the code it changes are in the same repo. With multiple repos, your cards live in one repo (the orchestrator repo, where orclite is installed) and each card says which other repo its worker should build in, so one backlog can drive work across many repos.

- A card names its repo, and it is one repo per card. If work needs two repos, make two cards with a dependency.
- The worker builds in a worktree of that repo, in `<root>/workspaces/<repo>/<card>`. `worktree.baseDir` does not apply there; `worktree.branchPrefix` does.
- The worker updates its card in the orchestrator checkout and commits it there. It never pushes.
- `done` and `clean` check that the card is Done in the orchestrator and that the branch is merged in the card's repo.
- `wrangle-clean-remote` only works on the orchestrator repo.
- If `enableMultiRepo` is `false`, a `repo:` label is ignored.

### Setting it up

1. In `.orclite/config.json` set `"enableMultiRepo": true` and `"repos": { "root": "~/orclite" }`.
2. Run `setup-repo` once in each repo the cards will build in (`-Target <repo>`), and commit what it creates there. A worker will not start in a repo that has not had it.
3. Give each card that builds elsewhere a `repo:` label (`card-new --repo web-app-2`, or `backlog task edit CARD-<N> -l repo:web-app-2`):
   - `repo:web-app-2` is looked up in `.orclite/repos.json`, and the card fails to start if it is not there.
   - `repo:AndyBevan/web-app` uses the existing clone at `<root>/repos/web-app` (clone it there yourself first; orclite does not clone).
   - No `repo:` label means the orchestrator repo itself, as without the flag.

`.orclite/repos.json`:

```json
{
  "repos": {
    "web-app-2": { "path": "~/code/web-app-2", "mainBranch": "main" },
    "product-a": {}
  }
}
```

`path` defaults to `<root>/repos/<name>`. `mainBranch` and `conventionsFile` (the file the worker is told to follow) default to the ones in `config.json`, and can be set per repo here.

## Tests

`pwsh test/run-tests.ps1 -Flavor ps1|sh|both` runs the Pester suite against fake agents (the sh flavor runs in WSL). `test/integration/` has scripts that run a real agent in a scratch repo and use tokens, so they are run on purpose: `smoke-single-repo.ps1` and `smoke-multi-repo.ps1` (each takes `-Root <scratch folder>`, and `-Keep` to leave the run behind; they copy your Claude login into a scratch Claude config and never change your own), and `setup-prompt-with-real-claude.ps1` for the setup prompt above.
