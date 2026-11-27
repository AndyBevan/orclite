
## The card

The card is task <task-id>, the file `<task-file>`. It lives in the orchestrator repo at `<orchestrator-root>`, not in your
worktree: your worktree is a checkout of a different repo. Run every `backlog` command for it from inside
`<orchestrator-root>`, and don't edit the card file any other way.

- Read it: `backlog task <task-id> --plain`.
- Start by setting it In Progress: `backlog task edit <task-id> -s "In Progress"`.
- Record assumptions and decisions as you go: `backlog task edit <task-id> --append-notes '...'`.
- After each change to the card, stage and commit the card file in the orchestrator repo
  (`git -C <orchestrator-root> add -- <task-file>`, then `git -C <orchestrator-root> commit -m "<task-id>: ..."`).
  Never push the orchestrator repo.
- Close it when your workflow says to: put your closing notes (what was verified, review results) in the final summary
  (`--final-summary`), then set it Done (`backlog task edit <task-id> -s Done`) and commit as above. Change nothing else
  about it. The card is not part of your branch, so closing it is separate from merging your work into `<main-branch>`.
