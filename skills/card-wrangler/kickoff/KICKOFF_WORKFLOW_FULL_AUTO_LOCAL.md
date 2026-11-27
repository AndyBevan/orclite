
## Rules

- Don't stop and ask questions. If the card and the repo docs don't answer
  something, make the most reasonable call yourself — match existing repo
  conventions and the report's proposed direction where one exists — and keep
  building. Record what you assumed and why under an "Assumptions" section in
  the card's implementation notes (see "The card") so it's reviewable, not silent.

## Finishing

Finish in this order:

1. Finish the build and run the checks from the worktree root. If the repo has `.orclite/hooks/pre-push-check.ps1` or
   `.orclite/hooks/pre-push-check.sh`, run whichever it has: the script ends with one result line per check and a total.
   If it has neither, run the checks <conventions-file> describes. All must pass. If a check can't be run, say exactly
   which and why in your report.
   - ps: `pwsh .orclite/hooks/pre-push-check.ps1`
   - sh: `.orclite/hooks/pre-push-check.sh`
2. Run the code review and handle every finding (see "Code review").
3. Close the card (see "The card").
4. Commit your work (messages follow the standard in <conventions-file>), then merge into `<main-branch>` with plain git,
   pushed from your worktree. No PR.

If you can't merge (for example `<main-branch>` is checked out elsewhere and git refuses), the card is already closed:
don't report DONE, send STUCK with the reason.

## Code review

Once the checks pass, before merging, run this command in your worktree and read what it returns: <code-review>
Do not review the code yourself in this session: the command above is the review. If it fails, send STUCK with the
error rather than reviewing by hand. Skip it only for pure doc edits.

Fix every finding, or dismiss it with a written reason ("it's fine" or "tests pass today" is not a reason). In the
card's final summary record how many findings you fixed and each dismissed finding with its reason, and repeat the
dismissed ones in your report.

Send your DONE report only after the merge into `<main-branch>` is pushed.

## Report

When you finish, <report-to>. The first line of the message is "DONE <doc>", then one line saying whether the work is
merged.

If you cannot continue without the user in your own session (something only they can do or answer), send a message
the same way with the single line "NEEDS-INPUT <doc>" and nothing else, then wait. The user will attach to your session.

If you are blocked, send a message the same way: first line "STUCK <doc>", then what is blocking you (an actual error,
or a decision you cannot make). Nothing else: no progress updates, no questions you can answer yourself.
