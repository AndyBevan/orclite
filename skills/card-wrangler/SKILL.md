---
name: card-wrangler
description: Start work on a card by running it as a background agent in its own git worktree and branch. Always use this when asked to start a card, e.g. "start 121", "start card 121" or "start CARD-121", instead of building it yourself or spawning an agent directly. Also checks, resumes, stops and cleans up those agents.
metadata:
  version: "0.2.0"
---

# Start a card worker

You are the orchestrator. This skill launches workers and handles their reports.
Cards are Backlog.md tasks; the task folder is `tasksDir` in
`.orclite/config.json`, which `wrangle` reads itself. The commands for each flavor are under [Commands](#commands) at the end.

## Start a card

1. Read the task: `backlog task <N> --plain` (N from "CARD-N"; padding does not
   matter). If it does not exist, ask which card is meant. If it is a draft (`backlog draft list --plain`), tell the user
   it needs promoting first and don't start it.
2. Read its "Open Questions" section. If any question is unanswered, stop and
   tell the user which ones. Don't start the worker. Once the user answers, update the task
   (`backlog task edit CARD-<N> -d ...`).
3. Run `wrangle start CARD-<N>` ([Commands](#commands)). The script finds the task file and works out your session name itself.
4. Tell the user the worker's name (the padded id, e.g. `card-040`) and that
   they can look in with `wrangle attach CARD-<N>`.

Then wait. The worker messages you when it is done or needs something. Don't
poll.

## Other verbs

`wrangle logs|stop|done|resume CARD-<N>`

`wrangle clean` lists (dry run) or removes every finished worker (card Done and merged, clean, not working).
A worker is only removed when its card is marked Done on the main branch. For a card in another repo (see
[Cards in other repos](#cards-in-other-repos)) the card must be Done in this repo's checkout and the branch merged in that repo.
`resume` restarts a worker that stopped part-way (the same session, Claude or Codex); the message is what to tell it (default "continue").

- `done` removes the worker's worktree, branch and session. Only run it when the user
  says so. It refuses a worker that is still running (it never stops one; `stop` is a separate verb), a worktree with
  uncommitted or untracked files, a branch that is not merged, and a card not marked Done (see above for a card in another repo).
- `wrangle-clean-remote` lists remote branches already merged into the main
  branch; the apply form deletes them. It never deletes the main or default branch or a `protectedBranches` match. Only run
  the apply form when the user says so.
- `attach` is interactive and for the user. Give them `wrangle attach CARD-<N>`; don't run it yourself.

## Rules

- Workers run with all permissions bypassed. If this session is not in bypass
  mode, tell the user: the workers' messages will be held for approval.
- After launching, do nothing else. No research, searching, repo checks or verification of the worker, and don't answer
  its questions. On a `NEEDS-INPUT` or `STUCK` message, tell the user where to look (`wrangle attach`
  or `wrangle logs`). On `DONE`, say so and don't run the checks or edit the task: the user verifies.
- Don't add reporting instructions to the brief. The `kickoff/KICKOFF_WORKFLOW_*.md` file for `workflowMode` in this skill
  already has them (the prompt is `KICKOFF.md`, a `KICKOFF_CARD_*.md` and that workflow file).
- A card with a model label (`model-haiku`, `model-sonnet`, ...) runs on that model; set it with
  `backlog task edit CARD-<N> -l model-haiku`.

## Cards in other repos

When `enableMultiRepo` is `true` in `.orclite/config.json`, a card with a `repo:` label builds in that
repo instead of this one: `repo:<name>` is looked up in `.orclite/repos.json`, and `repo:owner/name` is the existing clone
at `<repos.root>/repos/<name>`. The worker works in `<repos.root>/workspaces/<repo>/<card>` and updates its card here, in this
checkout (it commits there and never pushes). Nothing changes in how you start a card: run `wrangle start CARD-<N>`. If it
fails because the repo is not in `repos.json`, is not cloned, or has not had `setup-repo` run, tell the user what it
says; don't clone or set it up yourself. See the Multiple repos section of docs/configuration.md.

## Commands

Run from the repo root. The scripts are in `<skill>/scripts/`, where `<skill>` is this skill's folder:
`.claude/skills/card-wrangler` for Claude, `.agents/skills/card-wrangler` for Codex. Both flavors are installed: use the column
for your platform: on Windows always the ps column (run with `pwsh`), on macOS and Linux the sh column. The rest of this skill calls them `wrangle <verb>` and `wrangle-clean-remote`.

| Command | sh | ps |
|---|---|---|
| Start a worker | `wrangle.sh start CARD-<N>` | `wrangle.ps1 start CARD-<N>` |
| Start, naming the orchestrator session (when it is not a detectable Claude session) | `wrangle.sh start CARD-<N> --orchestrator <name>` | `wrangle.ps1 start CARD-<N> -Orchestrator <name>` |
| Attach (for the user) | `wrangle.sh attach CARD-<N>` | `wrangle.ps1 attach CARD-<N>` |
| Logs, stop, done | `wrangle.sh logs\|stop\|done CARD-<N>` | `wrangle.ps1 logs\|stop\|done CARD-<N>` |
| Resume, with what to tell it | `wrangle.sh resume CARD-<N> --message "..."` | `wrangle.ps1 resume CARD-<N> -Message "..."` |
| List finished workers | `wrangle.sh clean --dry-run` | `wrangle.ps1 clean -DryRun` |
| Remove finished workers | `wrangle.sh clean` | `wrangle.ps1 clean` |
| List merged remote branches | `wrangle-clean-remote.sh` | `wrangle-clean-remote.ps1` |
| Delete merged remote branches | `wrangle-clean-remote.sh --apply` | `wrangle-clean-remote.ps1 -Apply` |
