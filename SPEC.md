# Orchestration light: spec

## Aim

The most lightweight orchestration possible: a few light scripts. An orchestrator (a Claude or Codex session) hands a
card (a Backlog.md task) to a background agent. The launcher creates the card's worktree and branch, sets it up, then
starts the agent in it. The agent builds the card and reports back; in `FULL_AUTO_LOCAL` mode it also checks and reviews it and merges it.
The kit is the three skills in `skills/` (`backlog`, `card-new`, `slicemaster`), installed into a repo with `npx skills add`; what a repo
owns and edits is in `.orchestration/`, which `slicemaster/scripts/setup-repo.ps1` creates from its templates.

## Principles

- **Lightweight.** Few, small scripts. Keep v1 simple; do not overengineer.
- **Claude or Codex.** The same flow works on either.
- **Neutral kit, repo-specific hooks.** The kit assumes nothing about a repo. Anything repo-specific is a hook, or a
  custom piece added to the worker prompt.
- **Code does the mechanical work.** Creating worktrees, setting them up and running checks are done by scripts, not by
  instructions the agent is trusted to follow.
- **One kit, customised repos align to it.** A repo with its own needs stays aligned with this kit and
  adds hooks and a custom prompt file, rather than forking it.
- **PowerShell and sh.** Every script is intended to have an sh version. If something is easy in PowerShell but hard
  in sh, it should be raised with the user building this.
- **Testable without real agents.** The flow can be tested against fake agents in a scratch repo.

## Functional requirements

1. **Create cards.** Backlog.md tasks, active by default, draft only when asked. A card type is passed through, not
   validated. Cards stay simple: the outcome, not the plan.
2. **Start a card.** Create the worktree and branch, run the setup hook, build the worker prompt, start the agent in
   the worktree. The orchestrator is found automatically, so the agent knows who to report to.
3. **The agent's job.** Read the card, build it, and report DONE, NEEDS-INPUT or STUCK to the orchestrator (not in
   `NOREPORT` mode). In `FULL_AUTO_LOCAL` mode it also runs the repo's checks, runs a code review, merges to the main
   branch and pushes before reporting.
4. **Manage workers.** Attach to one, read its logs, stop it, resume it, remove it when done, clean up all finished
   ones.
5. **Worker prompt.** Built at launch from `kickoff/KICKOFF.md` (the task), then the `KICKOFF_*.md` files for `mode` in
   `.orchestration/orchestration-config.json` (required): `MINIMAL` = `KICKOFF_REPORT_ON.md`; `FULL_AUTO_LOCAL` =
   `KICKOFF_FULL_AUTO_LOCAL.md` then `KICKOFF_REPORT_ON.md`; `NOREPORT` = `KICKOFF_REPORT_NONE.md`. The repo's own
   `.orchestration/KICKOFF_CUSTOM.md` (if it has one) is appended at the end. In `MINIMAL` and `NOREPORT` the worker does not
   merge or set Done.
6. **Hooks.** A hook is a script in the repo's `.orchestration/` named after its event; the launcher runs it.
   - `post-worktree-create.ps1`: repo-specific worktree setup (for example copy `.env`, install dependencies).
   - `pre-push-check.ps1`: run the repo's checks and block the push if they fail. Needed only for `FULL_AUTO_LOCAL`; a stub
     in this kit until the repo fills it in.
   - The kit's own per-agent functions (the launcher's side) are listed in `HOOKS.md` in the skill folder.
7. **Worktrees.** One choke point (`Invoke-GitWt`) creates every worktree, for both agents, before the agent starts. It
   speaks `git-wt`'s (Worktrunk's) command line. The default backend is `git-wt-ps1`, plain git that also runs
   `post-worktree-create`. `git-wt` itself can be selected with `worktree.backend`. The two are meant to behave the
   same. Where a worker's worktree goes is decided in one function (`Get-WorktreePath`) from the required
   `worktree.baseDir` setting.
8. **Safe removal.** `done` and `clean` remove a worker only when its card is Done and its branch is merged. Order:
   safety checks, worktree, branch, session last. A running worker is refused, never stopped. A worktree with uncommitted
   or untracked files (rechecked just before removal) or an unmerged HEAD is refused. If the worktree cannot be removed
   the branch and session are kept.
9. **Remote cleanup.** `slice-clean-remote.ps1` lists remote branches merged into main and deletes them only with
   `-Apply`. It protects main, the remote's default branch and `protectedBranches` patterns, keeps a recovery ref for
   each deleted tip and pins each deletion to the tip it reported.
10. **Tests.** Pester 5 in `test/` (`eng/dev-install.ps1` installs Pester, `test/run-tests.ps1` runs them).

## Not done yet

- Removing worktrees uses plain git in the launchers, not the choke point, whichever backend made the worktree.
- The `git-wt` (Worktrunk) backend is selectable and has tests in this kit, which are skipped when `git-wt` is not installed.
- sh versions of the scripts.
- A smoke test with a real `claude --bg` (the tests use a fake `claude`).
- Parked: tiered code review, and how the agent is told to report back.
