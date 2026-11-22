---
name: slicemaster
description: Orchestrator only. Start a background worker on a card, e.g. "start CARD-7", or check on, read the logs of, stop or clean up a card worker. Use when asked to start, kick off or run a card.
metadata:
  version: "0.1.0"
---

# Start a card worker

You are the orchestrator. This skill launches workers and handles their reports.
Cards are Backlog.md tasks; the task folder is `tasksDir` in
`.orchestration/orchestration-config.json`, which `slice.ps1` reads itself. `<skill>` below is this skill's folder:
`.claude/skills/slicemaster` for Claude, `.agents/skills/slicemaster` for Codex.

## Start a card

1. Read the task: `backlog task <N> --plain` (N from "CARD-N"; padding does not
   matter). If it does not exist, ask which card is meant. If it is a draft (`backlog draft list --plain`), tell the user
   it needs promoting first and don't start it.
2. Read its "Open Questions" section. If any question is unanswered, stop and
   tell the user which ones. Don't start the worker. Once the user answers, update the task
   (`backlog task edit CARD-<N> -d ...`).
3. Run: `pwsh <skill>/scripts/slice.ps1 start CARD-<N>`.
   The script finds the task file and works out your session name itself.
4. Tell the user the worker's name (the padded id, e.g. `card-040`) and that
   they can look in with `pwsh <skill>/scripts/slice.ps1 attach CARD-<N>`.

Then wait. The worker messages you when it is done or needs something. Don't
poll.

## Other verbs

`pwsh <skill>/scripts/slice.ps1 logs|stop|done|resume CARD-<N>`

`pwsh <skill>/scripts/slice.ps1 clean -DryRun` lists every finished worker it would remove (card Done and merged, clean, not working);
without `-DryRun` it removes them. A worker is only removed when its card is marked Done on the main branch.
`resume` takes `-Message "..."` for what to tell the worker (default "continue"). `resume` restarts a worker that stopped part-way (the same session, Claude or Codex).
`start` takes `-Orchestrator <session name>` when this is not a Claude session the script can detect (Claude only).

- `done` removes the worker's worktree, branch and session. Only run it when the user
  says so. It refuses a worker that is still running (it never stops one; `stop` is a separate verb), a worktree with
  uncommitted or untracked files, a branch that is not merged, and a card not marked Done on the main branch.
- `pwsh <skill>/scripts/slice-clean-remote.ps1` lists remote branches already merged into the main
  branch; `-Apply` deletes them. It never deletes the main or default branch or a `protectedBranches` match. Only run
  `-Apply` when the user says so.
- `attach` is interactive and for the user. Give them `pwsh <skill>/scripts/slice.ps1 attach CARD-<N>`;
  don't run it yourself.

## Rules

- Workers run with all permissions bypassed. If this session is not in bypass
  mode, tell the user: the workers' messages will be held for approval.
- After launching, do nothing else. No research, searching, repo checks or verification of the worker, and don't answer
  its questions. On a `NEEDS-INPUT` or `STUCK` message, tell the user where to look (`slice.ps1 attach`
  or `slice.ps1 logs`). On `DONE`, say so and don't run the checks or edit the task: the user verifies.
- Don't add reporting instructions to the brief. `kickoff/KICKOFF.md` in this skill
  already has them.
- A card with a model label (`model-haiku`, `model-sonnet`, ...) runs on that model; set it with
  `backlog task edit CARD-<N> -l model-haiku`.
