#!/usr/bin/env bash
# Launch and manage one background Codex worker per Backlog.md task (card). Run through wrangle.sh. The sh twin of
# wrangle-codex.ps1.
#
# Usage: wrangle-codex.sh <verb> [<task>] [--message <text>] [--dry-run]
#
# Same idea as wrangle-claude.sh, but Codex has no background-session manager here, so this script makes the worktree itself
# and tracks the worker process. The prompt comes from ../kickoff and the settings from
# .orclite/config.json. The orchestrator repo is the one that contains this script. With enableMultiRepo, a card can name another repo for its worker to build in (see Multiple repos in docs/configuration.md). Codex ignores any 'model-<name>'
# label on the task.
#
# The worktree is card-040-codex in worktree.baseDir (or <repos.root>/workspaces/<repo>/ for a card in another repo), on
# branch card-040-codex, so it never clashes with a Claude
# worker on the same card. Worker state (prompt, events, errors, pid) is in <git dir>/wrangle-workers/<card>, which git never
# tracks.
#
#   start   Fill KICKOFF.md from the task and launch a worker. Run it from a Codex session (it reads CODEX_THREAD_ID): the
#           worker reports back to that session with `codex queue`.
#   attach  Resume the worker's session. Interactive: for the user, not the orchestrator.
#   logs    Print the worker's recent output.
#   stop    Stop the worker.
#   resume  Restart a worker that stopped part-way (codex exec resume on its session).
#   clean   Remove every finished worker (--dry-run first): card Done and merged, no uncommitted changes, not running.
#   done    Remove the worktree, branch, Codex session and worker state. Refuses if the worker is still running, the
#           worktree has uncommitted changes, the branch is not merged into origin/<main>, or the card is not marked Done
#           there.
#
# Examples:
#   wrangle-codex.sh start CARD-40
#   wrangle-codex.sh logs card-040

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/wrangle-common.sh"
parse_args "$@"

# --- helpers ---------------------------------------------------------------

# The folder holding worker state (prompt, events, errors, pid) for card $1: <git dir>/wrangle-workers/<card>, which git
# never tracks.
state_dir() {
    local gitdir
    gitdir=$(git -C "$REPO" rev-parse --git-common-dir)
    printf '%s/wrangle-workers/%s' "$(normalize_path "$gitdir" "$REPO")" "$1"
}

# The Codex session (thread) id, from the first thread.started event in the events file $1. Nothing if there is none.
thread_id() {
    [ -f "$1" ] || return 0
    jq -R -r 'fromjson? | select(type == "object" and .type == "thread.started") | .thread_id' "$1" | head -n 1
}

# When process $1 started, as ps prints it. With the pid it identifies the worker, so a reused pid is not mistaken for it.
process_start() { ps -o lstart= -p "$1" 2>/dev/null | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//'; }

# The pid file holds the process id and its start time. Prints the pid if that process is still the worker.
worker_pid() {
    local pid started
    [ -f "$1" ] || return 0
    pid=$(sed -n 1p "$1")
    started=$(sed -n 2p "$1")
    [ -n "$pid" ] || return 0
    if kill -0 "$pid" 2>/dev/null && [ "$(process_start "$pid")" = "$started" ]; then printf '%s' "$pid"; fi
    return 0
}

# The process ids below $1, deepest first, then $1 itself.
process_tree() {
    local child
    for child in $(pgrep -P "$1" 2>/dev/null); do process_tree "$child"; done
    echo "$1"
}

# Starts `codex $2...` in the folder $1 in the background, with its standard input, output and error in files ($3, $4, $5)
# so nothing holds our own output open. Writes the pid file ($6) and prints the pid.
launch_codex() {
    local dir=$1 input=$2 events=$3 errors=$4 pidfile=$5
    shift 5
    (cd "$dir" && exec nohup codex "$@" < "$input" > "$events" 2> "$errors") &
    local pid=$!
    disown "$pid" 2>/dev/null
    printf '%s\n%s\n' "$pid" "$(process_start "$pid")" > "$pidfile"
    printf '%s' "$pid"
}

# --- what the worker is told (the two parts of KICKOFF.md that differ from Claude) ------------------------

# Fills <code-review> in KICKOFF.md. A shell command, so the review runs as its own Codex process rather than inside the
# worker's session.
# shellcheck disable=SC2016 # the backticks are literal text for the worker
code_review_instruction() { printf '`codex review --base %s`' "$(main_branch)"; }

# Fills <report-to> in KICKOFF.md.
# shellcheck disable=SC2016 # the backticks are literal text for the worker
report_instruction() { printf 'run `codex queue --thread %s --message <text>` to send a message' "$1"; }

# --- hooks: what wrangle-common calls; each agent script supplies its own -------------------

worker_branch() { printf '%s-codex' "$1"; }

worker_worktree() { worktree_path "$(worker_branch "$1")"; }

# Does a session or worker state already exist for the card? (start, done and clean use it)
worker_exists() { [ -e "$(state_dir "$1")" ]; }

# Prints 'still running' if the card's worker process is running.
worker_running() {
    local dir
    dir=$(state_dir "$1")
    if [ -n "$(worker_pid "$dir/pid.txt")" ]; then printf 'still running'; fi
    return 0
}

# Who the worker reports to; fails if there is none.
orchestrator_name() {
    [ -n "${CODEX_THREAD_ID:-}" ] || fail 'not running inside a Codex session: CODEX_THREAD_ID is not set'
    printf '%s' "$CODEX_THREAD_ID"
}

# Starts Codex in the worktree ($1) in the background, with the prompt ($2), its events and errors in the worker state folder.
start_agent() {
    local dir pid
    dir=$(state_dir "$NAME")
    mkdir -p "$dir"
    printf '%s\n' "$2" > "$dir/prompt.txt"
    pid=$(launch_codex "$1" "$dir/prompt.txt" "$dir/events.jsonl" "$dir/errors.log" "$dir/pid.txt" exec --json --dangerously-bypass-approvals-and-sandbox -C "$1" -)
    echo "worker PID $pid; logs: $dir/events.jsonl"
}

# `codex exec resume` on the worker's session ($1 is the card), in its worktree ($2), with the message as the next prompt. The
# session id comes from the first run's events.jsonl; each resume logs to its own events-<time>.jsonl.
resume_agent() {
    local dir thread stamp pid
    dir=$(state_dir "$1")
    thread=$(thread_id "$dir/events.jsonl")
    [ -n "$thread" ] || fail "session id not found in $dir/events.jsonl"
    stamp=$(date +%Y%m%d-%H%M%S)
    printf '%s\n' "$MESSAGE" > "$dir/resume-prompt.txt"
    pid=$(launch_codex "$2" "$dir/resume-prompt.txt" "$dir/events-$stamp.jsonl" "$dir/errors-$stamp.log" "$dir/pid.txt" exec resume --json --dangerously-bypass-approvals-and-sandbox "$thread" -)
    echo "worker PID $pid; logs: $dir/events-$stamp.jsonl"
}

# Stops the running agent. Only the stop verb uses it: done, clean and resume refuse a running worker instead.
stop_agent() {
    local dir pid p
    dir=$(state_dir "$1")
    pid=$(worker_pid "$dir/pid.txt")
    [ -n "$pid" ] || fail "worker '$1' is not running"
    echo "stop worker PID $pid"
    if [ "$DRYRUN" = 1 ]; then return 0; fi
    for p in $(process_tree "$pid"); do kill -TERM "$p" 2>/dev/null; done
    sleep 1
    for p in $(process_tree "$pid"); do kill -KILL "$p" 2>/dev/null; done
    if kill -0 "$pid" 2>/dev/null; then fail "could not stop worker PID $pid"; fi
}

show_agent_logs() {
    local dir latest
    dir=$(state_dir "$1")
    [ -e "$dir" ] || fail "no worker named '$1'"
    # shellcheck disable=SC2012 # file names here are ours (events-<time>.jsonl); find -printf is not portable to bash 3.2 / macOS
    latest=$(ls -t "$dir"/events*.jsonl 2>/dev/null | head -n 1)
    if [ -n "$latest" ]; then tail -n 40 "$latest"; fi
    # shellcheck disable=SC2012 # same as above
    latest=$(ls -t "$dir"/errors*.log 2>/dev/null | head -n 1)
    if [ -n "$latest" ]; then tail -n 20 "$latest"; fi
    return 0
}

open_agent_session() {
    local dir thread
    dir=$(state_dir "$1")
    [ -e "$dir" ] || fail "no worker named '$1'"
    thread=$(thread_id "$dir/events.jsonl")
    [ -n "$thread" ] || fail "session id not yet in $dir/events.jsonl"
    echo "codex resume --include-non-interactive $thread"
    if [ "$DRYRUN" != 1 ]; then codex resume --include-non-interactive "$thread"; fi
}

# Nothing to stop: a Codex worker that is not running holds nothing open (a running one is refused before this).
stop_idle_sessions() { return 0; }

# Deletes the Codex session and the worker state folder. Returns 1 if the session could not be deleted.
remove_agent_session() {
    local dir thread
    dir=$(state_dir "$1")
    thread=$(thread_id "$dir/events.jsonl")
    if [ -n "$thread" ]; then
        if ! codex delete --force "$thread" >/dev/null; then echo "  could not delete Codex session $thread"; return 1; fi
    fi
    rm -rf "$dir"
    return 0
}

# --- main ------------------------------------------------------------------

command -v codex >/dev/null 2>&1 || fail 'Codex CLI (codex) not on PATH'
invoke_verb
