#!/usr/bin/env bash
# Shared by slice-claude.sh and slice-codex.sh: source it, do not run it. The sh twin of slice-common.ps1.
# Needs bash 3.2 or later, git and jq (jq reads orchestration-config.json and the agents' JSON).
#
# This kit lives in .claude/skills/slicemaster/ (scripts/ and kickoff/). What the repo owns and edits is in
# .orchestration/ at the repo root: orchestration-config.json, post-worktree-create.sh, pre-push-check.sh and
# KICKOFF_CUSTOM.md.
#
# Conventions: a function that can fail the whole run calls `fail`; a yes/no function returns 0 or 1; a function that
# "throws" in the PowerShell version prints its message and returns 1, and its caller decides what to do with it.
# The state a verb works on is in globals: REPO, SLICE_FILE, NAME (set by init_task) and VERB, TASK,
# MESSAGE, ORCHESTRATOR, DRYRUN (set by parse_args).

shopt -u patsub_replacement 2>/dev/null   # bash 5.2: a "&" in a ${x//a/b} replacement would otherwise be special

SLICE_SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ORCHESTRATION_DIR="$(cd "$SLICE_SCRIPTS_DIR/../../../.." && pwd)/.orchestration"
KICKOFF_DIR="$(dirname "$SLICE_SCRIPTS_DIR")/kickoff"
CONFIG_FILE="$ORCHESTRATION_DIR/orchestration-config.json"

# `fail` must stop the whole script even when it runs inside $( ), where a plain `exit` only leaves the subshell: it
# signals the main shell, which exits 1 from this trap.
trap 'exit 1' TERM
fail() {
    printf 'FAIL: %s\n' "$*" >&2
    kill -s TERM $$ 2>/dev/null
    exit 1
}

command -v jq >/dev/null 2>&1 || fail 'jq not on PATH (the sh scripts need jq to read JSON)'

# Puts the text of file $2 in the variable named $1, trailing newlines kept. Fails if the file cannot be read, so a missing
# file can never silently become empty text.
read_file() {
    local content_   # not "text": bash scopes locals dynamically, so a name the caller uses would be shadowed
    [ -r "$2" ] || fail "cannot read $2"
    IFS= read -r -d '' content_ < "$2"
    printf -v "$1" '%s' "$content_"
}

# An absolute path for $1 (relative to $2, default the current folder) with . and .. folded away. Nothing has to exist.
normalize_path() {
    local p=$1 base=${2:-$PWD} part
    local out=()
    case $p in /*) ;; *) p="$base/$p" ;; esac
    local IFS=/
    for part in $p; do
        case $part in
            '' | .) ;;
            ..) if [ ${#out[@]} -gt 0 ]; then unset "out[$((${#out[@]} - 1))]"; fi ;;
            *) out+=("$part") ;;
        esac
    done
    printf '/%s' "${out[@]}"
}

# The lines between the first two '---' lines of a task file, read from stdin: its YAML frontmatter. Everything else in the
# file (the description, notes) is ignored, so text there can never be mistaken for a field.
frontmatter() {
    tr -d '\r' | awk 'NR == 1 { if ($0 !~ /^[[:space:]]*---[[:space:]]*$/) exit; next } /^[[:space:]]*---[[:space:]]*$/ { exit } { print }'
}

# The frontmatter value of a one-line key, e.g. 'title'. YAML single quotes are undone ('' -> ').
task_field() {
    local line value q="'"
    line=$(frontmatter < "$1" | grep -E -m1 "^$2:[[:space:]]*[^[:space:]]")
    [ -n "$line" ] || return 0
    value=$(printf '%s' "$line" | sed -E "s/^$2:[[:space:]]*//; s/[[:space:]]+\$//")
    case $value in
        \'*\') value=${value#\'}; value=${value%\'}; value=${value//$q$q/$q} ;;
        \"*\") value=${value#\"}; value=${value%\"}; value=${value//\\\"/\"} ;;
    esac
    printf '%s' "$value"
}

# 'CARD-040: Minimal task runner'
card_title() {
    local id title
    id=$(task_field "$1" id)
    title=$(task_field "$1" title)
    if [ -z "$id" ] || [ -z "$title" ]; then fail "$1 has no id or title in its frontmatter"; fi
    printf '%s: %s' "$id" "$title"
}

# --- orchestration-config.json (read with jq) -------------------------------------------------------------
# Repo-specific values (task folder, branch) live there, not in the md files. tasksDir, mode and worktree.baseDir are
# required. mainBranch defaults to main. The other (conventionsFile) are needed only if KICKOFF.md use their placeholders.

config_check() {
    [ -f "$CONFIG_FILE" ] || fail "config not found: $CONFIG_FILE"
    jq -e 'type == "object" and has("tasksDir")' "$CONFIG_FILE" >/dev/null 2>&1 || fail "orchestration-config.json has no 'tasksDir'"
}

# The value of a jq path in the config (cfg .mode, cfg .worktree.baseDir), or nothing if it is not there.
cfg() { jq -r "($1) // empty" "$CONFIG_FILE"; }

tasks_dir() { cfg .tasksDir; }

# Find the task file for CARD-40 / card-040 / 40 in the configured task folder. Exactly one must match, so a typo
# fails here rather than launching a worker on the wrong task.
resolve_task_file() {
    local id=$1 lower number f pattern
    local found=()
    lower=$(printf '%s' "$id" | tr '[:upper:]' '[:lower:]')
    [[ $lower =~ ^(card-)?0*([0-9]+)$ ]] || fail "'$id' is not a task id (use CARD-40, card-040 or 40)"
    number=${BASH_REMATCH[2]}
    pattern="^card-0*$number - "
    while IFS= read -r f; do
        if [[ ${f##*/} =~ $pattern ]]; then found+=("$f"); fi
    done < <(card_files)
    [ ${#found[@]} -eq 1 ] || fail "expected one task file for '$id' in $(tasks_dir) (orchestration-config.json), found ${#found[@]}"
    printf '%s' "${found[0]}"
}

# The one place the launchers make worktrees. 'worktree.backend' in orchestration-config.json picks the backend: 'git-wt-sh'
# (the default: git-wt-sh-compat.sh over git-wt.sh, plain git, which also runs post-worktree-create.sh) or 'git-wt' (Worktrunk,
# which runs whatever hooks its own config names). 'git-wt-ps1' is accepted as another name for the default, so a config
# written for the PowerShell kit still works. Both take git-wt's command line and print its JSON.
invoke_git_wt() {
    local backend out rc configfile
    local cmd=()
    backend=$(cfg .worktree.backend)
    [ -n "$backend" ] || backend=git-wt-sh
    case $backend in
        git-wt-sh | git-wt-ps1)
            out=$("$SLICE_SCRIPTS_DIR/git-wt-sh-compat.sh" -C "$REPO" "$@")
            rc=$?
            ;;
        git-wt)
            # The repo's own Worktrunk config, if it has one, so the user's personal settings do not apply.
            configfile="$REPO/.config/worktrunk.toml"
            cmd=(git-wt -C "$REPO")
            if [ -f "$configfile" ]; then cmd+=(--config "$configfile"); fi
            out=$("${cmd[@]}" -y "$@")
            rc=$?
            ;;
        *)
            echo "orchestration-config.json 'worktree.backend' must be 'git-wt-sh' or 'git-wt', not '$backend'"
            return 1
            ;;
    esac
    if [ $rc -ne 0 ]; then echo "$backend $* failed (exit $rc)"; return 1; fi
    printf '%s\n' "$out"
}

# The prefix of a Claude worker's branch: worktree.branchPrefix in orchestration-config.json, else 'worktree-'.
branch_prefix() {
    local prefix
    prefix=$(cfg .worktree.branchPrefix)
    printf '%s' "${prefix:-worktree-}"
}

# Where a worker's worktree is: <worktree.baseDir>/<name>. worktree.baseDir in orchestration-config.json is required, relative
# to the repo; {repo} is the repo folder name.
worktree_path() {
    local base repo_name
    base=$(cfg .worktree.baseDir)
    [ -n "$base" ] || fail "orchestration-config.json has no 'worktree.baseDir'"
    repo_name=$(basename "$REPO")
    base=${base//\{repo\}/$repo_name}
    printf '%s/%s' "$(normalize_path "$base" "$REPO")" "$1"
}

# Makes the branch and worktree ($1 path, $2 branch, $3 base) and prints the worktree path; prints the reason and returns 1 if it cannot.
new_worktree() {
    local json
    json=$(invoke_git_wt switch "$2" --create --base "$3" --path "$1" --no-cd --format json) || { printf '%s\n' "$json"; return 1; }
    printf '%s' "$json" | jq -r .path
}

# Leave nothing half-made after a failed start, so a retry starts clean: remove the worktree and its branch.
remove_half_made() {
    git -C "$REPO" worktree remove --force --force "$1" 2>/dev/null
    git -C "$REPO" branch -D "$2" >/dev/null 2>&1
    return 0
}

# Makes a worker's branch and worktree ($1, $2) from the main branch. On failure nothing is left behind and the script fails.
new_worker_worktree() {
    local out
    if ! out=$(new_worktree "$1" "$2" "$(main_branch)"); then
        if [ -e "$1" ]; then remove_half_made "$1" "$2"; fi
        fail "could not create worktree $1: $out"
    fi
}

# Why `clean` must leave a worker alone, or nothing if it can go. Arguments: card, task file name, branch, worktree, target,
# and the agent's own answer (its wording of "still running"), empty when the worker is not running.
clean_skip_reason() {
    local card=$1 file=$2 branch=$3 worktree=$4 target=$5 running=$6
    if [ -n "$running" ]; then echo "$running"; return 0; fi
    if ! git -C "$REPO" rev-parse --verify -q "$branch" >/dev/null 2>&1; then echo "no branch $branch"; return 0; fi
    if ! is_merged "$branch" "$target"; then echo "$branch is not merged into $target"; return 0; fi
    if ! card_done "$file" "$target"; then echo "the card is not marked Done on $target"; return 0; fi
    worktree_blocker "$worktree" "$target"
}

# Why a worker's worktree must not be removed: uncommitted changes (tracked or untracked), or a HEAD that is not merged
# into the target ($2). Nothing if it is safe, or if there is no worktree.
worktree_blocker() {
    local worktree=$1 target=$2 head
    [ -d "$worktree" ] || return 0
    # A folder git no longer knows (for example left behind by a removal that was interrupted) has no .git file.
    if [ ! -e "$worktree/.git" ]; then echo 'leftover folder, not a git worktree (delete it by hand, then run again)'; return 0; fi
    if [ -n "$(git -C "$worktree" status --porcelain --untracked-files=all)" ]; then echo 'worktree has uncommitted changes'; return 0; fi
    head=$(git -C "$worktree" rev-parse HEAD)
    if ! is_merged "$head" "$target"; then echo "worktree HEAD is not merged into $target"; fi
    return 0
}

# Removes a worker's worktree ($1, if it has one) and then its branch ($2). If the worktree is still there afterwards, the
# branch is kept and this returns 1.
remove_worktree_and_branch() {
    local worktree=$1 branch=$2
    if [ -d "$worktree" ]; then
        # Recheck just before removing: --force --force discards anything added since the safety checks ran.
        if [ -n "$(git -C "$worktree" status --porcelain --untracked-files=all)" ]; then echo "  $worktree changed since it was checked, not removed"; return 1; fi
        git -C "$REPO" worktree remove --force --force "$worktree"
        if [ -e "$worktree" ]; then echo "  could not remove $worktree"; return 1; fi
    fi
    git -C "$REPO" branch -D "$branch" >/dev/null 2>&1
    return 0
}

# --- the worker lifecycle ---------------------------------------------------------------------------------
# The steps and their order are fixed here. What differs between Claude and Codex is in the hooks each agent script
# defines (see the hooks section of slice-claude and slice-codex). The agent script sets VERB, TASK, MESSAGE and DRYRUN; invoke_verb runs it.

start_worker() {
    assert_task_committed
    local orchestrator branch worktree prompt out
    orchestrator=$(orchestrator_name)
    branch=$(worker_branch "$NAME")
    worktree=$(worker_worktree "$NAME")
    if worker_exists "$NAME" || [ -e "$worktree" ]; then fail "worker '$NAME' already exists (slice.sh done $TASK removes it)"; fi
    prompt=$(get_prompt "$(card_title "$SLICE_FILE")" "$(task_field "$SLICE_FILE" id)" "$(task_path)" "$NAME" "$(code_review_instruction)" "$(report_instruction "$orchestrator")")
    echo "start '$NAME' in $worktree (branch $branch, orchestrator $orchestrator)"
    if [ "$DRYRUN" = 1 ]; then echo '--- prompt ---'; echo "$prompt"; return 0; fi

    new_worker_worktree "$worktree" "$branch"
    if ! out=$(start_agent "$worktree" "$prompt"); then
        remove_half_made "$worktree" "$branch"
        remove_agent_session "$NAME"
        fail "could not start the worker: $out"
    fi
    echo "$out"
}

# Restart a worker that stopped part-way (for example at a usage limit), keeping its conversation.
resume_worker() {
    local worktree running
    worktree=$(worker_worktree "$NAME")
    worker_exists "$NAME" || fail "no worker named '$NAME' to resume (use slice.sh start)"
    running=$(worker_running "$NAME")
    if [ -n "$running" ]; then fail "'$NAME' is $running"; fi
    [ -d "$worktree" ] || fail "no worktree at $worktree"
    echo "resume '$NAME' in $worktree"
    if [ "$DRYRUN" = 1 ]; then return 0; fi
    resume_agent "$NAME" "$worktree"
}

# Remove one finished worker: check it is safe, then the worktree, then the branch, then the session last.
remove_worker() {
    local branch worktree running
    branch=$(worker_branch "$NAME")
    worktree=$(worker_worktree "$NAME")
    worker_exists "$NAME" || fail "no worker named '$NAME'"
    running=$(worker_running "$NAME")
    if [ -n "$running" ]; then fail "worker '$NAME' is $running; stop it first"; fi
    assert_safe_to_remove "$branch" "$worktree" "$(basename "$SLICE_FILE")"
    echo "remove $worktree, branch $branch and the worker's session"
    if [ "$DRYRUN" = 1 ]; then return 0; fi
    stop_idle_sessions "$NAME" || fail "could not stop the session of '$NAME', so the worktree was left alone"
    remove_worktree_and_branch "$worktree" "$branch" || fail "could not remove the worktree $worktree"
    remove_agent_session "$NAME" || fail "could not remove the session of '$NAME'; its worktree and branch are already gone"
}

# Remove every finished worker, for every card. A worker goes only if it is not running, its branch is merged (see
# merge_target), its card is Done and its worktree is clean (no uncommitted or untracked files, HEAD merged). Everything else is
# skipped and the reason printed.
clear_workers() {
    local target card file branch worktree has_worktree skip
    target=$(merge_target)
    while IFS="$(printf '\t')" read -r card file <&3; do
        branch=$(worker_branch "$card")
        worktree=$(worker_worktree "$card")
        has_worktree=no
        if [ -d "$worktree" ]; then has_worktree=yes; fi
        if ! worker_exists "$card" && [ "$has_worktree" = no ]; then continue; fi

        skip=$(clean_skip_reason "$card" "$file" "$branch" "$worktree" "$target" "$(worker_running "$card")")
        if [ -n "$skip" ]; then echo "skip   $card: $skip"; continue; fi
        echo "remove $card (worktree $has_worktree)"
        if [ "$DRYRUN" = 1 ]; then continue; fi

        if ! stop_idle_sessions "$card"; then echo "skip   $card: its session would not stop, worktree left alone"; continue; fi
        if ! remove_worktree_and_branch "$worktree" "$branch"; then echo "skip   $card: the worktree could not be removed, branch and session kept"; continue; fi
        if ! remove_agent_session "$card"; then echo "  could not remove the session of $card"; fi
    done 3< <(all_cards)
}

# Sets up the repo and task for the verb, then runs it.
invoke_verb() {
    if [ "$VERB" = clean ]; then
        init_repo
        config_check
    else
        [ -n "$TASK" ] || fail "$VERB needs a task id (CARD-40)"
        init_task "$TASK"
    fi
    case $VERB in
        start) start_worker ;;
        resume) resume_worker ;;
        clean) clear_workers ;;
        done) remove_worker ;;
        stop) stop_agent "$NAME" ;;
        logs) show_agent_logs "$NAME" ;;
        attach) open_agent_session "$NAME" ;;
    esac
    exit 0
}

# Reads the arguments every launcher takes: <verb> [<task>] [--message <text>] [--orchestrator <name>] [--dry-run].
parse_args() {
    VERB='' TASK='' MESSAGE='continue' ORCHESTRATOR='' DRYRUN=0
    local positional=()
    while [ $# -gt 0 ]; do
        case $1 in
            --message | --orchestrator)
                [ $# -ge 2 ] || fail "$1 needs a value"
                if [ "$1" = --message ]; then MESSAGE=$2; else ORCHESTRATOR=$2; fi
                shift
                ;;
            --dry-run) DRYRUN=1 ;;
            -*) fail "unknown option '$1'" ;;
            *) positional+=("$1") ;;
        esac
        shift
    done
    VERB=${positional[0]:-}
    TASK=${positional[1]:-}
    case $VERB in
        start | attach | logs | stop | done | resume | clean) ;;
        '') fail 'missing verb: start, attach, logs, stop, done, resume or clean' ;;
        *) fail "unknown verb '$VERB': use start, attach, logs, stop, done, resume or clean" ;;
    esac
}

# KICKOFF.md, then the files for orchestration-config.json 'mode' (below), then the repo's own KICKOFF_CUSTOM.md at the end if
# it has one. Printed as it is, trailing newlines included.
kickoff_template() {
    local mode parts part text piece custom
    mode=$(cfg .mode)
    case $mode in
        MINIMAL) parts=REPORT_ON ;;
        FULL_AUTO_LOCAL) parts='FULL_AUTO_LOCAL REPORT_ON' ;;
        NOREPORT) parts=REPORT_NONE ;;
        *) fail "orchestration-config.json 'mode' must be one of MINIMAL, FULL_AUTO_LOCAL, NOREPORT, not '$mode'" ;;
    esac
    read_file text "$KICKOFF_DIR/KICKOFF.md"
    for part in $parts; do
        read_file piece "$KICKOFF_DIR/KICKOFF_$part.md"
        text+=$piece
    done
    custom="$ORCHESTRATION_DIR/KICKOFF_CUSTOM.md"
    if [ -f "$custom" ]; then read_file piece "$custom"; text+=$piece; fi
    printf '%s' "$text"
}

# Fills one placeholder in PROMPT (a variable of get_prompt). $3 is 1 for a placeholder only some modes use.
fill_placeholder() {
    local placeholder=$1 value=$2 mode_only=$3
    case $PROMPT in
        *"$placeholder"*) ;;
        *)
            if [ -n "$value" ] && [ "$mode_only" != 1 ]; then fail "KICKOFF.md has no $placeholder"; fi
            return 0
            ;;
    esac
    [ -n "$value" ] || fail "KICKOFF.md uses $placeholder but orchestration-config.json has no value for it"
    PROMPT=${PROMPT//"$placeholder"/$value}
}

# Fill the placeholders in the prompt. Arguments: title, id, task path, name, code review phrase, report-to phrase. The last
# two are the phrases that differ between Claude and Codex; each launcher builds them. The first three, and <conventions-file>
# if the repo has that setting, must appear in KICKOFF.md. The other four are used only by some modes, so a mode may leave
# them out. A placeholder that is present but has no value fails, so a renamed placeholder can't silently produce a prompt
# with raw text in it.
get_prompt() {
    local PROMPT
    PROMPT=$(kickoff_template)
    fill_placeholder '<task-id: title>' "$1" 0
    fill_placeholder '<task-id>' "$2" 0
    fill_placeholder '<task-file>' "$3" 0
    fill_placeholder '<doc>' "$4" 1
    fill_placeholder '<code-review>' "$5" 1
    fill_placeholder '<report-to>' "$6" 1
    fill_placeholder '<main-branch>' "$(main_branch)" 1
    fill_placeholder '<conventions-file>' "$(cfg .conventionsFile)" 0
    printf '%s' "$PROMPT"
}

# The path of the task file as the worker sees it, relative to the repo root.
task_path() { printf '%s/%s' "$(tasks_dir)" "$(basename "$SLICE_FILE")"; }

# The branch the worker merges into (orchestration-config.json 'mainBranch', default main).
main_branch() {
    local main
    main=$(cfg .mainBranch)
    printf '%s' "${main:-main}"
}

# The worker's worktree is made from the committed main branch, so a task that is untracked or edited but not committed
# (promoting a draft or editing a task leaves it that way) would be missing or stale there.
assert_task_committed() {
    if [ -n "$(git -C "$REPO" status --porcelain -- "$SLICE_FILE")" ]; then
        fail "the task file is untracked or has uncommitted changes: commit it first, because the worker's worktree is made from the committed main branch ($SLICE_FILE)"
    fi
}

# Fetches origin/<main> and prints the ref a worker branch must be merged into: origin/<main>, or local <main> if
# the repo has no origin. Merged into origin/<main> also means pushed.
merge_target() {
    local main
    main=$(main_branch)
    if ! git -C "$REPO" remote get-url origin >/dev/null 2>&1; then printf '%s' "$main"; return 0; fi
    git -C "$REPO" fetch -q origin "$main" || fail "could not fetch origin/$main to check the merge"
    printf 'origin/%s' "$main"
}

is_merged() { git -C "$REPO" merge-base --is-ancestor "$1" "$2" 2>/dev/null; }

# `done` calls this before it deletes a worker's worktree and branch. Fails unless the worktree is clean (see
# worktree_blocker), the branch is merged (see merge_target) and the card is marked Done there. Arguments: branch, worktree,
# task file name.
assert_safe_to_remove() {
    local branch=$1 worktree=$2 file=$3 target blocker
    target=$(merge_target)
    blocker=$(worktree_blocker "$worktree" "$target")
    if [ -n "$blocker" ]; then fail "$blocker: $worktree"; fi
    is_merged "$branch" "$target" || fail "branch '$branch' is not merged into $target"
    card_done "$file" "$target" || fail "the card is not marked Done on $target"
}

# Sets REPO to the repo this script is in. `clean` uses it because it works on every card, not one.
init_repo() {
    REPO=$(git -C "$SLICE_SCRIPTS_DIR" rev-parse --show-toplevel 2>/dev/null)
    [ -n "$REPO" ] || fail "$SLICE_SCRIPTS_DIR is not inside a git repo"
}

# The task files in the task folder, one path per line. Files that are not named "card-<N> - <title>.md" are ignored.
card_files() {
    local f
    for f in "$REPO/$(tasks_dir)"/card-*.md; do
        [ -e "$f" ] || continue
        if [[ ${f##*/} =~ ^card-[0-9]+\ -\  ]]; then printf '%s\n' "$f"; fi
    done
}

# The padded id of a task file ($1, a path or just the name): card-040. Session, worktree and branch are named after it.
card_name() {
    local base=${1##*/}
    printf '%s' "${base%% - *}"
}

# Every task, for `clean`, as "<card-040><TAB><file name>" lines.
all_cards() {
    local f
    while IFS= read -r f; do
        printf '%s\t%s\n' "$(card_name "$f")" "${f##*/}"
    done < <(card_files)
}

# True if the task's status is Done on the target ($2, origin/<main>), where the worker's own commit puts it. $1 is the task
# file name. A branch with no commits is trivially "merged", so merged alone does not mean finished.
card_done() {
    local text
    text=$(git -C "$REPO" show "$2:$(tasks_dir)/$1" 2>/dev/null) || return 1
    printf '%s\n' "$text" | frontmatter | grep -Eq '^status:[[:space:]]*Done[[:space:]]*$'
}

# Sets REPO (the repo this script is in), SLICE_FILE (the task file for CARD-40 / card-040 / 40) and NAME.
# Session, worktree and branch are named after the padded id (card-040): short enough for the Windows 260-character path
# limit that node_modules would otherwise hit.
init_task() {
    init_repo
    config_check
    SLICE_FILE=$(resolve_task_file "$1")
    NAME=$(card_name "$SLICE_FILE")
}
