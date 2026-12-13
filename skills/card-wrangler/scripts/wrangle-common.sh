#!/usr/bin/env bash
# Shared by wrangle-claude.sh and wrangle-codex.sh: source it, do not run it. The sh twin of wrangle-common.ps1.
# Needs bash 3.2 or later, git and jq (jq reads config.json and the agents' JSON).
#
# orclite lives in .claude/skills/card-wrangler/ (scripts/ and kickoff/). What the repo owns and edits is in
# .orclite/ at the repo root: config.json, post-worktree-create.sh, pre-push-check.sh and
# KICKOFF_CUSTOM.md.
#
# Conventions: a function that can fail the whole run calls `fail`; a yes/no function returns 0 or 1; a function that
# "throws" in the PowerShell version prints its message and returns 1, and its caller decides what to do with it.
# The state a verb works on is in globals: REPO (the repo the card builds in), TARGET_EXTERNAL, TARGET_NAME, TARGET_MAIN,
# TARGET_CONVENTIONS, CARD_FILE, NAME (set by init_task) and VERB, TASK,
# MESSAGE, ORCHESTRATOR, DRYRUN (set by parse_args).

shopt -u patsub_replacement 2>/dev/null   # bash 5.2: a "&" in a ${x//a/b} replacement would otherwise be special

WRANGLE_SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$WRANGLE_SCRIPTS_DIR/repo-root.sh"
ORCH="$(get_repo_root || exit 1)"   # the orchestrator repo: the one these scripts are installed in
ORCLITE_DIR="$ORCH/.orclite"
KICKOFF_DIR="$(dirname "$WRANGLE_SCRIPTS_DIR")/kickoff"
CONFIG_FILE="$ORCLITE_DIR/config.json"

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

# --- config.json (read with jq) -------------------------------------------------------------
# Repo-specific values (task folder, branch) live there, not in the md files. tasksDir, workflowMode and worktree.baseDir are
# required. mainBranch defaults to main. The other (conventionsFile) are needed only if KICKOFF.md use their placeholders.

config_check() {
    [ -f "$CONFIG_FILE" ] || fail "config not found: $CONFIG_FILE"
    jq -e 'type == "object" and has("tasksDir")' "$CONFIG_FILE" >/dev/null 2>&1 || fail "config.json has no 'tasksDir'"
}

# The value of a jq path in the config (cfg .workflowMode, cfg .worktree.baseDir), or nothing if it is not there.
cfg() { jq -r "($1) // empty" "$CONFIG_FILE"; }

tasks_dir() { cfg .tasksDir; }

# --- multi-repo (config.json 'enableMultiRepo': true) ---------------------------------------------------
# The orchestrator repo (ORCH) is the one these scripts are installed in: it holds config.json and the cards. A card may name
# another repo with a 'repo:<name>' label, and the worker then builds in a worktree of that repo. REPO is the repo the
# worker builds in (the orchestrator itself unless the card names another). With the flag off or no 'repo:' label, nothing
# here changes how a card is handled.

multi_repo() { [ "$(cfg .enableMultiRepo)" = true ]; }

# True when the current card builds in a repo other than the orchestrator.
external_repo() { [ "${TARGET_EXTERNAL:-0}" = 1 ]; }

expand_home() {
    local p=$1
    # shellcheck disable=SC2088 # the case matches a literal ~/ prefix and expands it by hand
    case $p in
        '~') p=$HOME ;;
        '~/'*) p=$HOME/${p#'~/'} ;;
    esac
    normalize_path "$p" "$ORCH"
}

# config.json 'repos.root': the folder with repos/ (the clones) and workspaces/ (the worktrees). Empty if it is not set.
repos_root() {
    local root
    root=$(cfg .repos.root)
    [ -n "$root" ] || return 0
    expand_home "$root"
}

# The repo a card's 'repo:<name>' label names (e.g. 'repo:product-a' or 'repo:AndyBevan/product-a'), or nothing. The label is a
# block list item ('  - repo:product-a') or in a flow list ('labels: [repo:product-a]'), in the frontmatter only.
card_repo_label() {
    local line item labels
    while IFS= read -r line; do
        if [[ $line =~ ^[[:space:]]+-[[:space:]]+[\"\']?repo:([^[:space:]\"\']+) ]]; then printf '%s' "${BASH_REMATCH[1]}"; return 0; fi
        if [[ $line =~ ^labels:[[:space:]]*\[(.*)\] ]]; then
            labels=${BASH_REMATCH[1]}
            while IFS= read -r item; do
                item=$(printf '%s' "$item" | sed -E "s/^[[:space:]\"']+//; s/[[:space:]\"']+\$//")
                if [[ $item =~ ^repo:(.+)$ ]]; then printf '%s' "${BASH_REMATCH[1]}"; return 0; fi
            done < <(printf '%s\n' "$labels" | tr ',' '\n')
        fi
    done < <(frontmatter < "$1")
}

# Sets REPO, TARGET_EXTERNAL, TARGET_NAME and TARGET_MAIN for the card in file $1: the orchestrator repo unless multi-repo is on
# and the card names another. 'repo:<name>' is looked up in repos.json (.orclite/, or config.json 'repos.catalog');
# 'repo:owner/name' is the existing clone at <repos.root>/repos/<name>. On failure it puts the reason in REPO_ERROR and
# returns 1. Call it directly, not inside $( ), so the globals are set.
set_card_repo() {
    local file=$1 spec root name path catalog top main='' conventions=''
    REPO=$ORCH TARGET_EXTERNAL=0 TARGET_NAME=$(basename "$ORCH") TARGET_MAIN='' TARGET_CONVENTIONS='' REPO_ERROR=''
    multi_repo || return 0
    spec=$(card_repo_label "$file")
    [ -n "$spec" ] || return 0
    root=$(repos_root)
    if [ -z "$root" ]; then
        REPO_ERROR="config.json has 'enableMultiRepo': true but no 'repos.root' (for example \"repos\": { \"root\": \"~/orclite\" })"
        return 1
    fi
    if [[ $spec =~ ^[A-Za-z0-9_.-]+/([A-Za-z0-9_.-]+)$ ]]; then
        name=${BASH_REMATCH[1]}
        path="$root/repos/$name"
    elif [[ $spec =~ ^[A-Za-z0-9_.-]+$ ]]; then
        name=$spec
        catalog=$(cfg .repos.catalog)
        catalog="$ORCLITE_DIR/${catalog:-repos.json}"
        if [ ! -f "$catalog" ]; then REPO_ERROR="repo '$name' is not in the catalog: $catalog does not exist"; return 1; fi
        if ! jq -e --arg n "$name" '.repos | has($n)' "$catalog" >/dev/null 2>&1; then REPO_ERROR="repo '$name' is not in $catalog"; return 1; fi
        path=$(jq -r --arg n "$name" '.repos[$n].path // empty' "$catalog")
        if [ -n "$path" ]; then path=$(expand_home "$path"); else path="$root/repos/$name"; fi
        main=$(jq -r --arg n "$name" '.repos[$n].mainBranch // empty' "$catalog")
        conventions=$(jq -r --arg n "$name" '.repos[$n].conventionsFile // empty' "$catalog")
    else
        REPO_ERROR="'repo:$spec' in $file is not a repo name or owner/name"
        return 1
    fi
    case $name in . | ..) REPO_ERROR="'repo:$spec' in $file is not a repo name or owner/name"; return 1 ;; esac
    top=''
    if [ -d "$path" ]; then top=$(git -C "$path" rev-parse --show-toplevel 2>/dev/null); fi
    if [ -z "$top" ]; then REPO_ERROR="repo '$spec' is not cloned at $path (clone it there, or set 'path' for it in repos.json)"; return 1; fi
    REPO=$top TARGET_EXTERNAL=1 TARGET_NAME=$name TARGET_MAIN=$main TARGET_CONVENTIONS=$conventions
}

# A worker needs the repo's own hooks (.orclite/hooks, made by setup-repo): without them it would build in an unprepared
# worktree. Only a repo other than the orchestrator can be missing them here.
assert_repo_set_up() {
    external_repo || return 0
    compgen -G "$REPO/.orclite/hooks/post-worktree-create.*" >/dev/null ||
        fail "repo '$TARGET_NAME' is not set up for orclite (no .orclite/hooks). Run once: $WRANGLE_SCRIPTS_DIR/setup-repo.sh --target $REPO"
}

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
    [ ${#found[@]} -eq 1 ] || fail "expected one task file for '$id' in $(tasks_dir) (config.json), found ${#found[@]}"
    printf '%s' "${found[0]}"
}

# The one place the launchers make worktrees. 'worktree.manager' in config.json picks what makes them: 'git-scripts'
# (the default: git-wt-sh-compat.sh over git-wt.sh, plain git, which also runs post-worktree-create.sh) or 'worktrunk'
# (which runs whatever hooks its own config names). Both take git-wt's command line and print its JSON. The older
# 'worktree.backend' setting is still read when 'manager' is absent: 'git-wt-ps1' and 'git-wt-sh' mean git-scripts,
# 'git-wt' means worktrunk.
invoke_git_wt() {
    local manager backend out rc setting=worktree.manager
    manager=$(cfg .worktree.manager)
    if [ -z "$manager" ]; then
        backend=$(cfg .worktree.backend)
        case $backend in
            '' | git-wt-sh | git-wt-ps1) manager=git-scripts ;;
            git-wt) manager=worktrunk ;;
            *) manager=$backend; setting=worktree.backend ;;
        esac
    fi
    case $manager in
        git-scripts)
            out=$("$WRANGLE_SCRIPTS_DIR/git-wt-sh-compat.sh" -C "$REPO" "$@")
            rc=$?
            ;;
        worktrunk)
            out=$(git-wt -C "$REPO" -y "$@")
            rc=$?
            ;;
        *)
            echo "config.json '$setting' is '$manager': set 'worktree.manager' to 'git-scripts' or 'worktrunk'"
            return 1
            ;;
    esac
    if [ $rc -ne 0 ]; then echo "$manager $* failed (exit $rc)"; return 1; fi
    printf '%s\n' "$out"
}

# The prefix of a Claude worker's branch: worktree.branchPrefix in config.json, else 'worktree-'.
branch_prefix() {
    local prefix
    prefix=$(cfg .worktree.branchPrefix)
    printf '%s' "${prefix:-worktree-}"
}

# Where a worker's worktree is: <worktree.baseDir>/<name>. worktree.baseDir in config.json is required, relative
# to the repo; {repo} is the repo folder name.
worktree_path() {
    local base repo_name
    # A card in another repo (multi-repo) goes in <repos.root>/workspaces/<repo>/<name> instead.
    if external_repo; then printf '%s/workspaces/%s/%s' "$(repos_root)" "$TARGET_NAME" "$1"; return 0; fi
    base=$(cfg .worktree.baseDir)
    [ -n "$base" ] || fail "config.json has no 'worktree.baseDir'"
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

# Deletes folder $1, trying again with a growing wait (0.4s doubling to 3s, six tries, about 11s in all) because deletes fail
# while a process is still exiting. Only likely on Windows (Git Bash): Linux and macOS can delete a folder a process has open,
# so there the first rm succeeds and this never waits. Returns 1 if it is still there; never fails the script, so the caller can leave it be.
remove_folder_with_retry() {
    local dir=$1 delay=0.4 try
    for try in 1 2 3 4 5 6; do
        if [ -e "$dir" ]; then rm -rf "$dir" 2>/dev/null; fi
        if [ ! -e "$dir" ]; then return 0; fi
        if [ "$try" -lt 6 ]; then sleep "$delay"; case $delay in 0.4) delay=0.8 ;; 0.8) delay=1.6 ;; *) delay=3 ;; esac; fi
    done
    return 1
}

# Removes a worker's worktree ($1, if it has one) and then its branch ($2). If the worktree is still there afterwards, the
# branch is kept and this returns 1.
remove_worktree_and_branch() {
    local worktree=$1 branch=$2
    if [ -d "$worktree" ]; then
        # Recheck just before removing: --force --force discards anything added since the safety checks ran.
        if [ -n "$(git -C "$worktree" status --porcelain --untracked-files=all)" ]; then echo "  $worktree changed since it was checked, not removed"; return 1; fi
        git -C "$REPO" worktree remove --force --force "$worktree"
        if [ -e "$worktree" ]; then
            # A stopped session's process can hold the folder for a moment after it is killed, and git removes the files but
            # not the folder (and has already forgotten the worktree). Wait for it, then clean up what is left.
            if ! remove_folder_with_retry "$worktree"; then echo "  could not remove $worktree"; return 1; fi
            git -C "$REPO" worktree prune
        fi
    fi
    git -C "$REPO" branch -D "$branch" >/dev/null 2>&1
    return 0
}

# --- the worker lifecycle ---------------------------------------------------------------------------------
# The steps and their order are fixed here. What differs between Claude and Codex is in the hooks each agent script
# defines (see the hooks section of wrangle-claude and wrangle-codex). The agent script sets VERB, TASK, MESSAGE and DRYRUN; invoke_verb runs it.

start_worker() {
    assert_repo_set_up
    assert_task_committed
    local orchestrator branch worktree prompt out
    orchestrator=$(orchestrator_name)
    branch=$(worker_branch "$NAME")
    worktree=$(worker_worktree "$NAME")
    if worker_exists "$NAME" || [ -e "$worktree" ]; then fail "worker '$NAME' already exists (wrangle.sh done $TASK removes it)"; fi
    prompt=$(get_prompt "$(card_title "$CARD_FILE")" "$(task_field "$CARD_FILE" id)" "$(task_path)" "$NAME" "$(code_review_instruction)" "$(report_instruction "$orchestrator")")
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
    worker_exists "$NAME" || fail "no worker named '$NAME' to resume (use wrangle.sh start)"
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
    assert_safe_to_remove "$branch" "$worktree" "$(basename "$CARD_FILE")"
    echo "remove $worktree, branch $branch and the worker's session"
    if [ "$DRYRUN" = 1 ]; then return 0; fi
    stop_idle_sessions "$NAME" || fail "could not stop the session of '$NAME', so the worktree was left alone"
    # Not an error: leave the worktree, branch and session as they are, and run done again later.
    if ! remove_worktree_and_branch "$worktree" "$branch"; then echo "left in place: $worktree, its branch and the session; run done again later"; return 0; fi
    remove_agent_session "$NAME" || fail "could not remove the session of '$NAME'; its worktree and branch are already gone"
}

# Remove every finished worker, for every card. A worker goes only if it is not running, its branch is merged (see
# merge_target), its card is Done and its worktree is clean (no uncommitted or untracked files, HEAD merged). Everything else is
# skipped and the reason printed.
clear_workers() {
    local target card file branch worktree has_worktree skip
    while IFS="$(printf '\t')" read -r card file <&3; do
        # Each card is checked against its own repo (the orchestrator's, unless the card names another).
        if ! set_card_repo "$ORCH/$(tasks_dir)/$file"; then echo "skip   $card: $REPO_ERROR"; continue; fi
        target=$(merge_target)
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
                # shellcheck disable=SC2034 # read by the launcher that sources this file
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

# The prompt is four pieces, one file each: KICKOFF.md (what every worker is told), then KICKOFF_CARD_LOCAL.md or
# KICKOFF_CARD_MULTI_REPO.md (where the card lives and how to update it: the two cases of enableMultiRepo), then
# KICKOFF_WORKFLOW_<workflowMode>.md for config.json 'workflowMode' (how far the worker goes and how it reports), then the repo's own
# KICKOFF_CUSTOM.md at the end if it has one. Each piece covers one choice, so they combine in any way. Printed as it is,
# trailing newlines included.
kickoff_template() {
    local mode card text piece custom
    mode=$(cfg .workflowMode)
    case $mode in
        MINIMAL | FULL_AUTO_LOCAL | NOREPORT) ;;
        *) fail "config.json 'workflowMode' must be one of MINIMAL, FULL_AUTO_LOCAL, NOREPORT, not '$mode'" ;;
    esac
    card=LOCAL
    if external_repo; then card=MULTI_REPO; fi
    read_file text "$KICKOFF_DIR/KICKOFF.md"
    read_file piece "$KICKOFF_DIR/KICKOFF_CARD_$card.md"; text+=$piece
    read_file piece "$KICKOFF_DIR/KICKOFF_WORKFLOW_$mode.md"; text+=$piece
    custom="$ORCLITE_DIR/KICKOFF_CUSTOM.md"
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
    [ -n "$value" ] || fail "KICKOFF.md uses $placeholder but config.json has no value for it"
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
    fill_placeholder '<orchestrator-root>' "$ORCH" 1
    fill_placeholder '<conventions-file>' "$(conventions_file)" 0
    printf '%s' "$PROMPT"
}

# The path of the task file as the worker sees it, relative to the repo root.
task_path() {
    # A card in another repo is not under the worker's worktree, so the worker gets its full path.
    if external_repo; then printf '%s' "$CARD_FILE"; return 0; fi
    printf '%s/%s' "$(tasks_dir)" "$(basename "$CARD_FILE")"
}

# The conventions file the worker follows: the repo's own entry in repos.json if it has one (multi-repo), else config.json 'conventionsFile'.
conventions_file() {
    if external_repo && [ -n "$TARGET_CONVENTIONS" ]; then printf '%s' "$TARGET_CONVENTIONS"; return 0; fi
    cfg .conventionsFile
}

# The branch the worker merges into (config.json 'mainBranch', default main).
main_branch() {
    local main
    if external_repo && [ -n "$TARGET_MAIN" ]; then printf '%s' "$TARGET_MAIN"; return 0; fi
    main=$(cfg .mainBranch)
    printf '%s' "${main:-main}"
}

# The worker's worktree is made from the committed main branch, so a task that is untracked or edited but not committed
# (promoting a draft or editing a task leaves it that way) would be missing or stale there.
assert_task_committed() {
    # A card in another repo stays in the orchestrator checkout: the worker's worktree is made from the other repo.
    if external_repo; then return 0; fi
    if [ -n "$(git -C "$REPO" status --porcelain -- "$CARD_FILE")" ]; then
        fail "the task file is untracked or has uncommitted changes: commit it first, because the worker's worktree is made from the committed main branch ($CARD_FILE)"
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

# Sets REPO to the repo being worked on. `clean` uses it because it works on every card, not one.
init_repo() {
    REPO=$(get_repo_root) || fail "cannot find the repo root"
    TARGET_EXTERNAL=0 TARGET_NAME=$(basename "$REPO") TARGET_MAIN='' TARGET_CONVENTIONS=''
}

# The task files in the task folder, one path per line. Files that are not named "card-<N> - <title>.md" are ignored.
card_files() {
    local f
    for f in "$ORCH/$(tasks_dir)"/card-*.md; do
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
    # A card in another repo is updated by its worker in the orchestrator checkout (not pushed), so read it there.
    if external_repo; then
        [ -f "$ORCH/$(tasks_dir)/$1" ] && frontmatter < "$ORCH/$(tasks_dir)/$1" | grep -Eq '^status:[[:space:]]*Done[[:space:]]*$'
        return
    fi
    text=$(git -C "$REPO" show "$2:$(tasks_dir)/$1" 2>/dev/null) || return 1
    printf '%s\n' "$text" | frontmatter | grep -Eq '^status:[[:space:]]*Done[[:space:]]*$'
}

# Sets REPO (the repo the card builds in: this one unless the card names another), CARD_FILE (the task file for CARD-40 / card-040 / 40) and NAME.
# Session, worktree and branch are named after the padded id (card-040): short enough for the Windows 260-character path
# limit that node_modules would otherwise hit.
init_task() {
    init_repo
    config_check
    CARD_FILE=$(resolve_task_file "$1")
    set_card_repo "$CARD_FILE" || fail "$REPO_ERROR"
    NAME=$(card_name "$CARD_FILE")
}
