---
name: card-new
description: Create a new card (work item) in this repo from a title and description. Use when asked to write, add, create or log a card, task or idea, e.g. "add a card for X". Not for finding, updating or finishing an existing card.
metadata:
  version: "0.2.0"
---

# Create a card

Cards are Backlog.md tasks in `backlog/tasks/`. Do not number them or edit the files by hand: `card-new` (see Scripts below)
calls `backlog task create`, which does the numbering (`CARD-NNN`), and the file.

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
2. Run `card-new` at the repo root (see Scripts below for the options, and for how to pass
   the description text as `$d`).
3. **A card that is recorded but not ready to start is a draft.** If the user wants it written down but not started yet,
   create it as a draft with no acceptance criteria, and start the description with this in bold, with who, when and why filled in:

   **Status: ON HOLD.** Recorded by <who> on <date> because <why>. Do not launch this until the user says it is ready.
4. A new card is created active by default (`backlog/tasks/`, id `CARD-NNN`). Make it a draft only when the user asks for
   a draft (`backlog/drafts/`, id `DRAFT-NNN`).
5. Do not commit unless the user asks.
6. Closing notes do not exist at creation: the worker writes them as the task's final summary
   (`kickoff/KICKOFF_CARD_*.md` in the `card-wrangler` skill). Change a card afterwards with `backlog task edit` (see the `backlog` skill).
7. If `.orclite/config.json` has `"enableMultiRepo": true` and the card should be built in another repo, pass `repo`
   (label `repo:<name>` or `repo:owner/name`) and tell the user which repo you set. Without a `repo:` label the card builds
   in this repo.

## Scripts

Options: `type` (optional, passed through as given), `model` (label `model-<name>`; the worker runs on it), `repo` (label `repo:<name>`; multi-repo only), `dep` (cards it
waits for), `draft` (create as a draft; see steps 3 and 4).

`<skill>` is this skill's folder: `.claude/skills/card-new` for Claude, `.agents/skills/card-new` for Codex. Both scripts are
installed: use the section for your platform: on Windows always ps (PowerShell, run with `pwsh`), on macOS and Linux sh.

### sh

#### Command

`--title`, `--description`, `--ac` and `--dep` (repeat for more than one), `--type`, `--model`, `--repo`, `--draft`. `$d` is the
description text (see below).

```bash
<skill>/card-new.sh --title "Add retry to scan runs" --description "$d" --ac "one" --ac "two" --model haiku --dep CARD-40
```

#### Passing the description

A description often contains code, backticks, quotes or several lines, which bash rewrites or runs inside double quotes
(a backtick runs a command). Put it in a heredoc with a quoted `'EOF'` (nothing inside is expanded) and set `d` before the
call. The closing `EOF` must be at the start of its line. The `backlog` skill has the same rule for notes and summaries.

```bash
d=$(cat <<'EOF'
Intent: add retry to `scan`; it's "flaky" today.
EOF
)
```

### ps

#### Command

`-Title`, `-Description`, `-Ac` and `-Dep` (arrays), `-Type`, `-Model`, `-Repo`, `-Draft`. `$d` is the description text (see below).

```powershell
<skill>/card-new.ps1 -Title "Add retry to scan runs" -Description $d -Ac "one","two" -Model haiku -Dep CARD-40
```

#### Passing the description

A description often contains code, backticks, quotes or several lines, which PowerShell rewrites inside double quotes (a
backtick is an escape). Put it in a single-quoted here-string (nothing inside is expanded) and set `$d` before the call.
The closing `'@` must be at the start of its line. The `backlog` skill has the same rule for notes and summaries.

```powershell
$d = @'
Intent: add retry to `scan`; it's "flaky" today.
'@
```

From bash or zsh (macOS, Linux, or Git Bash on Windows) run it through `pwsh -Command`, and do not put the here-string
inside `pwsh -Command '...'`: its `@'` ends the shell's own quote. Use a heredoc and an environment variable instead
(`-File` would keep only one `-Ac`):

```bash
d=$(cat <<'EOF'
Intent: add retry to `scan`; it's "flaky" today.
EOF
)
D="$d" pwsh -Command '<skill>/card-new.ps1 -Title "Add retry to scan runs" -Description $env:D -Ac "one","two"'
```
