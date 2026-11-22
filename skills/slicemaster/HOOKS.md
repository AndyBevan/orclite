# Agent hooks

The functions each agent (Claude, Codex) supplies so the shared worker lifecycle in `slice-common.ps1` can run its fixed steps.

| Hook | What it does |
|---|---|
| `Get-WorkerBranch` | Branch name (`worktree-card-001` or `card-001-codex`) |
| `Get-WorkerWorktree` | Worktree path: `Get-WorktreePath` of the worker's name (`card-001`, or `card-001-codex`), under `worktree.baseDir` |
| `Test-WorkerExists` | Does a session or worker state already exist for the card? (used by `start`, `done` and `clean`) |
| `Test-WorkerRunning` | Is it working now? Returns the "still working" or "still running" text, or nothing |
| `Get-OrchestratorName` | Who the worker reports to (Claude session name, Codex thread id); fails if there is none |
| `Start-Agent` | Launch the agent in the worktree with the prompt; throws if it did not start |
| `Resume-Agent` | Restart it with the "continue" message |
| `Stop-Agent` | Stop the running agent (only the `stop` verb uses it; `done`, `clean` and `resume` refuse a running worker instead) |
| `Show-AgentLogs` | Print recent output |
| `Open-AgentSession` | Attach, interactive |
| `Stop-IdleSessions` | Stop the card's finished (idle) sessions so they let go of the worktree folder (Windows cannot delete a folder an idle session has open); returns success. `done` and `clean` call it after the safety checks and before removing the worktree |
| `Remove-AgentSession` | Delete the session and worker state; returns success. This is always the last step of removal, after the safety checks, the worktree and the branch (also called by `start` to clean up when the agent fails to launch) |
| `Get-CodeReviewInstruction`, `Get-ReportInstruction` | The two prompt phrases |
