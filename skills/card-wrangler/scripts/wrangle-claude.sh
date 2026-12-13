#!/usr/bin/env bash
# Launch and manage one background Claude worker per Backlog.md task (card). Run through wrangle.sh. The sh twin of
# wrangle-claude.ps1.
#
# Usage: wrangle-claude.sh <verb> [<task>] [--message <text>] [--orchestrator <name>] [--dry-run]
#
# The task is given by id: CARD-40, card-040 or 40 (the number is matched ignoring zero padding). The worker, its session,
# its worktree and its branch are all named after the padded id (card-040). The prompt comes from ../kickoff and the
# settings from .orclite/config.json. The orchestrator repo is the one that contains this script. With enableMultiRepo, a card can name another repo for its worker to build in (see Multiple repos in docs/configuration.md).
#
#   start   Fill KICKOFF.md from the task and launch a worker in its own worktree. The model comes from a 'model-<name>'
#           label on the task, else 'defaultWorkerModel' in config.json, else nothing is passed (the user's
#           default).
#   attach  Open the worker's session. Interactive: for the user, not the orchestrator.
#   logs    Print the worker's recent output.
#   stop    Stop the worker.
#   resume  Restart a worker that stopped part-way (for example at a usage limit), keeping its conversation. --message is
#           what to tell it (default "continue").
#   clean   Remove every finished worker (--dry-run first): card Done and merged, no uncommitted changes, not working.
#   done    Remove the worker's sessions, worktree and branch (claude rm). Refuses if the worktree has uncommitted
#           changes, the branch is not merged into origin/<main>, or the card is not marked Done there.
#
# --orchestrator is the session name the worker reports back to. It defaults to the Claude session this script was
# launched from, so it is only needed when run outside a session. --dry-run prints what would run and changes nothing.
#
# Examples:
#   wrangle-claude.sh start CARD-40
#   wrangle-claude.sh logs card-040

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/wrangle-common.sh"
parse_args "$@"

# --- helpers ---------------------------------------------------------------

# Every session on this machine, as a JSON array. Read once per run by load_sessions, which fails the whole run if 'claude agents'
# fails or does not print JSON: "no sessions" must never be guessed from an error.
SESSIONS='[]'
load_sessions() {
    local out
    out=$(claude agents --json --all) || fail "'claude agents' failed, so the sessions are unknown"
    SESSIONS=$(printf '%s' "$out" | jq -c 'if type == "array" then . else [] end') || fail "could not read the session list from 'claude agents'"
    [ -n "$SESSIONS" ] || fail "'claude agents' printed no session list"
}

# The JSON of every session called $1, one per line.
find_sessions() {
    printf '%s' "$SESSIONS" | jq -c --arg name "$1" '.[] | select(type == "object" and (.name // null) == $name)'
}

# A resume leaves the old session behind with the same name, so take the newest: that is the live conversation.
find_session() {
    find_sessions "$1" | jq -s -c 'sort_by(.startedAt // 0) | last // empty'
}

# The ids of every session called $1, one per line.
session_ids() { find_sessions "$1" | jq -r '.sessionId'; }

# claude rm on every session called $1. Returns 1 if any failed.
remove_sessions() {
    local ok=0 id
    for id in $(session_ids "$1"); do
        if ! claude rm "${id:0:8}" >/dev/null; then ok=1; echo "  could not remove session $id"; fi
    done
    return $ok
}

# The Claude session this script was launched from: walk up the process tree until a process id matches a running
# session. Prints nothing outside a session.
caller_session_name() {
    local sessions pid line
    sessions=$(claude agents --json) || fail "'claude agents' failed, so this session cannot be identified"
    sessions=$(printf '%s' "$sessions" | jq -r '(if type == "array" then .[] else empty end) | select(type == "object" and has("pid")) | "\(.pid) \(.name)"') || fail "could not read the session list from 'claude agents'"
    pid=$$
    while [ -n "$pid" ] && [ "$pid" -gt 1 ] 2>/dev/null; do
        line=$(printf '%s\n' "$sessions" | awk -v p="$pid" '$1 == p { sub(/^[^ ]+ /, ""); print; exit }')
        if [ -n "$line" ]; then printf '%s' "$line"; return 0; fi
        pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
    done
}

# The model a task's 'model-<name>' label names, or nothing. The label is a block list item ('  - model-haiku') or in a flow list
# ('labels: [model-haiku]'), in the frontmatter only.
task_model_label() {
    local line item labels
    while IFS= read -r line; do
        if [[ $line =~ ^[[:space:]]+-[[:space:]]+[\"\']?model-([^[:space:]\"\']+) ]]; then printf '%s' "${BASH_REMATCH[1]}"; return 0; fi
        if [[ $line =~ ^labels:[[:space:]]*\[(.*)\] ]]; then
            labels=${BASH_REMATCH[1]}
            while IFS= read -r item; do
                item=$(printf '%s' "$item" | sed -E "s/^[[:space:]\"']+//; s/[[:space:]\"']+\$//")
                if [[ $item =~ ^model-(.+)$ ]]; then printf '%s' "${BASH_REMATCH[1]}"; return 0; fi
            done < <(printf '%s\n' "$labels" | tr ',' '\n')
        fi
    done < <(frontmatter < "$CARD_FILE")
}

is_known_model() { [[ $1 =~ ^(haiku|sonnet|opus|fable|claude-[a-z0-9.-]+)$ ]]; }

# The model the worker runs on: the task's label, else 'defaultWorkerModel' in config.json, else nothing is
# printed and the worker gets the user's default. An unrecognised value prints the reason and returns 1, so a typo cannot launch
# a worker on the wrong model.
worker_model() {
    local model
    model=$(task_model_label)
    [ -n "$model" ] || model=$(cfg .defaultWorkerModel)
    [ -n "$model" ] || return 0
    if ! is_known_model "$model"; then
        echo "model '$model' is not recognised (use haiku, sonnet, opus, fable or a full claude-... model id); set it with a 'model-<name>' label on $CARD_FILE or in 'defaultWorkerModel' in config.json"
        return 1
    fi
    printf '%s' "$model"
}

# --- what the worker is told (the two parts of KICKOFF.md that differ from Codex) ------------------------

# Fills <code-review> in KICKOFF.md.
# shellcheck disable=SC2016 # the backticks are literal text for the worker
code_review_instruction() { printf '%s' '`/code-review medium`.'; }

# Fills <report-to> in KICKOFF.md.
report_instruction() { printf 'use SendMessage to send a message to the session named %s' "$1"; }

# Runs `claude` in $1 with the other arguments, and prints what it says. Workers inherit this process's environment.
invoke_claude() {
    local dir=$1
    shift
    (cd "$dir" && claude "$@" 2>&1)
}

# --- hooks: what wrangle-common calls; each agent script supplies its own -------------------

worker_branch() { printf '%s%s' "$(branch_prefix)" "$1"; }

worker_worktree() { worktree_path "$1"; }

# Does a session or worker state already exist for the card? (start, done and clean use it)
worker_exists() { [ -n "$(find_sessions "$1")" ]; }

# Prints 'still working' if the card's worker is working now.
worker_running() {
    local active
    active=$(find_sessions "$1" | jq -r 'select((.state // "") | IN("working", "running")) | .name')
    if [ -n "$active" ]; then printf 'still working'; fi
    return 0
}

# Who the worker reports to; fails if there is none.
orchestrator_name() {
    local name=$ORCHESTRATOR
    [ -n "$name" ] || name=$(caller_session_name)
    [ -n "$name" ] || fail 'not running inside a Claude session: pass --orchestrator <session name>'
    printf '%s' "$name"
}

# Starts Claude in the worktree ($1) with the prompt ($2). Prints the "backgrounded" line; prints the reason and returns 1 if
# no session started.
start_agent() {
    local model out started
    # shellcheck disable=SC2153 # NAME is set by init_task in wrangle-common.sh
    local claude_args=(--bg --name "$NAME" --dangerously-skip-permissions)
    model=$(worker_model) || { printf '%s\n' "$model"; return 1; }
    if [ -n "$model" ]; then claude_args+=(--model "$model"); fi
    out=$(invoke_claude "$1" "${claude_args[@]}" "$2")
    started=$(printf '%s\n' "$out" | grep -m1 'backgrounded')
    if [ -z "$started" ]; then printf 'claude --bg did not start a session:\n%s\n' "$out"; return 1; fi
    printf '%s' "$started" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//'
}

# $1 is the card, $2 the worktree.
resume_agent() {
    local session id out started
    session=$(find_session "$1")
    id=$(printf '%s' "$session" | jq -r '.sessionId')
    out=$(invoke_claude "$2" --bg --resume "$id" --name "$1" --dangerously-skip-permissions "$MESSAGE")
    started=$(printf '%s\n' "$out" | grep -m1 'backgrounded')
    if [ -z "$started" ]; then fail "claude --bg --resume did not start a session:
$out"; fi
    echo "$started" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//'
}

# attach / logs / stop: find the session by name ($1), then run one claude command ($2) on it.
invoke_on_session() {
    local session id
    session=$(find_session "$1")
    [ -n "$session" ] || fail "no session named '$1'"
    id=$(printf '%s' "$session" | jq -r '.sessionId' | cut -c1-8)
    echo "claude $2 $id ($1)"
    if [ "$DRYRUN" = 1 ]; then return 0; fi
    claude "$2" "$id"
    exit $?
}

# Stops the running agent. Only the stop verb uses it: done, clean and resume refuse a running worker instead.
stop_agent() { invoke_on_session "$1" stop; }

# Stops the card's finished (idle) sessions so they let go of the worktree folder: on Windows an idle background session
# keeps its folder open and the folder cannot be deleted. Returns 1 if one will not stop. A working session is refused before this.
stop_idle_sessions() {
    local ok=0 id
    for id in $(session_ids "$1"); do
        if ! claude stop "${id:0:8}" >/dev/null; then ok=1; echo "  could not stop session $id"; fi
    done
    return $ok
}

show_agent_logs() { invoke_on_session "$1" logs; }

open_agent_session() { invoke_on_session "$1" attach; }

# claude rm on every session with the card's name (a resume leaves the old one behind). Returns 1 if any failed.
# A failed start may have left a session behind that load_sessions did not see, so start reads the list again.
remove_agent_session() {
    if [ "$VERB" = start ]; then load_sessions; fi
    remove_sessions "$1"
}

# --- main ------------------------------------------------------------------

command -v claude >/dev/null 2>&1 || fail 'claude not on PATH'
load_sessions
invoke_verb
