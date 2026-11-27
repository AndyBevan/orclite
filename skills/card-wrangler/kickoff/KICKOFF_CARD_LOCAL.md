
## The card

The card is task <task-id>, the file `<task-file>` in your worktree. Use the `backlog` CLI from your worktree root for
everything to do with it.

- Read it: `backlog task <task-id> --plain`.
- Start by setting it In Progress: `backlog task edit <task-id> -s "In Progress"`.
- Record assumptions and decisions as you go: `backlog task edit <task-id> --append-notes '...'`.
- Close it when your workflow says to: put your closing notes (what was verified, review results) in the final summary
  (`--final-summary`), then set it Done (`backlog task edit <task-id> -s Done`). Change nothing else about it. The card is
  part of your branch, so this goes into the same commit as the work, and `<main-branch>` never has finished code on a
  card that is not Done.
