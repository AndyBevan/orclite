---
name: backlog
description: Find, read, update or finish a Backlog.md task in this repo, e.g. "what's next", "show the drafts", "what depends on TASK-40", "work on TASK-40", "mark it done". Not needed for questions or research that do not touch tasks.
metadata:
  version: "0.3.0"
---

# Working with tasks

Tasks are Backlog.md tasks in `backlog/tasks/`. Use only the `backlog` CLI to read or change them; never edit the
files by hand. `backlog <command> --help` lists every option.

## Read

```sh
backlog task list --plain                          # all tasks; add --status "To Do", --ready
backlog task TASK-40 --plain                       # one task, with its dependency graph
backlog search "retry" --plain
backlog board
backlog draft list --plain                         # drafts
```

## Change

```sh
backlog task edit TASK-40 -s "In Progress"
backlog task edit TASK-40 --append-notes '...'     # adds to the notes
backlog task edit TASK-40 --final-summary '...'    # replaces the summary
backlog task edit TASK-40 -s Done
```

## Hazards

- **Replace versus append.** `--final-summary` and `-d` replace what is there; `--append-notes` adds to it.

## Quoting text

Notes, summaries and descriptions often contain code, backticks, quotes or several lines. A shell rewrites or runs some
of that inside double quotes (a backtick is an escape in PowerShell and runs a command in bash), so the saved text is not
what you wrote. Put such text in a single-quoted literal and pass the variable. Nothing inside single quotes is expanded in
either shell.

```bash
d=$(cat <<'EOF'
Renamed `Foo` to `Bar`; it's "done".
EOF
)
backlog task edit TASK-40 --append-notes "$d"
```

```powershell
$d = @'
Renamed `Foo` to `Bar`; it's "done".
'@
backlog task edit TASK-40 --append-notes $d
```

The closing marker (`EOF`, `'@`) must be at the start of its line. A short one-line value with no apostrophe can be
single-quoted inline.
