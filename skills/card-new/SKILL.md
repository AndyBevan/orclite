---
name: card-new
description: Create a new card (work item) in this repo from a title and description. Use when asked to write, add, create or log a card, task or idea, e.g. "add a card for X". Not for finding, updating or finishing an existing card.
metadata:
  version: "0.1.0"
---

# Create a card

Cards are Backlog.md tasks in `backlog/tasks/`. Do not number them or edit the files by hand: `card-new.ps1` in this
folder calls `backlog task create`, which does the numbering (`CARD-NNN`), and the file.

**Keep cards simple.** Don't overengineer or overcomplicate. Solve only the minimum needed to deliver the functionality.

## Steps

1. Work out the inputs. Ask the user only for what you cannot infer:
   - **Title**: short, no `CARD-N:` prefix.
   - **Description**: markdown laid out as in `card-template.md` (Intent, Scope with explicit out-of-scope, Open
     Questions: `None.` if none, because a launched worker stops on unanswered ones). Drop sections that do not apply.
   - **Ac**: one acceptance criterion per entry. Add `The repo checks pass`
     on cards that change code.

   Before running, re-read the draft against the Intent. Cut anything the user did not ask for (a safety check, a
   warning for a rare case) and anything that is how rather than what, or ask the user.
2. Run from the repo root (`<skill>` is this skill's folder: `.claude/skills/card-new` for Claude, `.agents/skills/card-new` for Codex):

   ```powershell
   pwsh -Command '<skill>/card-new.ps1 -Title "..." -Description $d -Ac "one","two" -Model haiku -Dep CARD-40'
   ```

   (`$d` is the description text; see Quoting text below.) Options: `-Type` (optional, passed through as given), `-Model` (label `model-<name>`; the worker runs on it), `-Dep` (cards it waits for),
   `-Draft` (create as a draft; see steps 3 and 4).
3. **A card that is recorded but not ready to start is a draft.** If the user wants it written down but not started yet,
   create it with `-Draft` and no `-Ac`, and start the description with this in bold, with who, when and why filled in:

   **Status: ON HOLD.** Recorded by <who> on <date> because <why>. Do not launch this until the user says it is ready.
4. A new card is created active by default (`backlog/tasks/`, id `CARD-NNN`). Pass `-Draft` only when the user asks for
   a draft (`backlog/drafts/`, id `DRAFT-NNN`).
5. Do not commit unless the user asks.

## Quoting text

A description often contains code, backticks, quotes or several lines. A shell rewrites or runs some of that inside double
quotes (a backtick is an escape in PowerShell and runs a command in bash). Put it in a single-quoted literal and pass the
variable; nothing inside single quotes is expanded in either shell.

In PowerShell (Windows), set `$d` first, in the same `-Command` as the call:

```powershell
$d = @'
Intent: add retry to `scan`; it's "flaky" today.
'@
```

In bash or zsh (macOS, Linux, or Git Bash on Windows) do not put the here-string inside `pwsh -Command '...'`: its `@'` ends the shell's own
quote. Put the text in a heredoc and pass it in an environment variable instead (`-File` would keep only one `-Ac`):

```bash
d=$(cat <<'EOF'
Intent: add retry to `scan`; it's "flaky" today.
EOF
)
D="$d" pwsh -Command '<skill>/card-new.ps1 -Title "Add retry to scan runs" -Description $env:D -Ac "one","two"'
```

The closing `'@` or `EOF` must be at the start of its line. The `backlog` skill has the same rule for notes and summaries.

Closing notes do not exist at creation: the worker writes them as the task's final summary (`kickoff/KICKOFF.md` in the `slicemaster` skill).
Change a card afterwards with `backlog task edit` (see the `backlog` skill).
