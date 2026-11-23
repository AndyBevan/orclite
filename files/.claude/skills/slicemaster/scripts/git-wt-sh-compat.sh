#!/usr/bin/env bash
# git-wt's command line and JSON, on top of git-wt.sh. It only translates. The sh twin of git-wt-ps1-compat.ps1.
#
# Supports the three git-wt commands the launchers use. Anything else fails.
#   switch <branch> --create --base <ref> --path <dir> [--no-cd] [--format json]
#   list [--format json]
#   remove <dir> [--foreground] [--no-delete-branch] [--format json]
# -C <folder> means "run as if started in <folder>" (the same as git -C). --config <file>, --config-set <x> and -y are
# accepted and ignored. --no-cd and --foreground are accepted and ignored too: the script never changes folder and always
# runs in the foreground. Prints JSON only.
#
# Example:
#   git-wt-sh-compat.sh -C . switch card-001 --create --base main --path ../repo-card-001 --format json

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
core="$dir/git-wt.sh"

die() { echo "git-wt-sh-compat.sh: $*" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || die 'jq not on PATH'

# Split the arguments into the command words (switch, the branch or folder) and the options.
folder='' base='' path='' create=0 keep_branch=0
words=()
while [ $# -gt 0 ]; do
    case $1 in
        -C | --config | --config-set | --base | --path | --format)
            [ $# -ge 2 ] || die "$1 needs a value"
            case $1 in -C) folder=$2 ;; --base) base=$2 ;; --path) path=$2 ;; esac
            shift
            ;;
        --create) create=1 ;;
        --no-delete-branch) keep_branch=1 ;;
        -*) ;;
        *) words+=("$1") ;;
    esac
    shift
done
command=${words[0]:-}
target=${words[1]:-}

# What every call to the core script gets.
core_args=()
if [ -n "$folder" ]; then core_args+=(--repo "$folder"); fi

case $command in
    switch)
        [ $create -eq 1 ] || die 'switch: only --create is supported'
        extra=(--branch "$target" --path "$path")
        if [ -n "$base" ]; then extra+=(--base "$base"); fi
        made=$("$core" create "${core_args[@]}" "${extra[@]}") || exit 1
        printf '%s' "$made" | jq -c '{action: "created", branch: .branch, path: .path}'
        ;;
    list)
        listed=$("$core" list "${core_args[@]}") || exit 1
        printf '%s' "$listed" | jq -c '{items: map({worktree: {path: .path, main: .isMain}} + (if .branch then {branch: .branch} else {} end) + {head: {sha: .head}})}'
        ;;
    remove)
        # git-wt deletes the branch unless told not to; the core keeps it unless told to.
        extra=(--path "$target")
        if [ $keep_branch -eq 0 ]; then extra+=(--delete-branch); fi
        removed=$("$core" remove "${core_args[@]}" "${extra[@]}") || exit 1
        printf '%s' "$removed" | jq -c '{action: "removed", path: .path}'
        ;;
    *) die "unsupported command '$command' (supported: switch, list, remove)" ;;
esac
