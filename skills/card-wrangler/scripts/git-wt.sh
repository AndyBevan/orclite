#!/usr/bin/env bash
# Make, list or remove git worktrees with plain git. Prints JSON. The sh twin of git-wt.ps1.
#
# Usage: git-wt.sh <create|list|remove> [--repo <folder>] [--branch <name>] [--base <ref>] [--path <dir>] [--delete-branch]
#
#   create  makes a branch (--branch) and a worktree for it (--path), then runs .orclite/hooks/post-worktree-create.sh if it
#           exists. If the hook fails the worktree is left in place and this script fails. Prints {"branch","path"}.
#   list    prints every worktree of the repo, the main checkout first: [{"path","head","branch","isMain"}, ...]
#   remove  removes the worktree at --path. Refuses one with uncommitted changes. The branch is kept unless --delete-branch is
#           given, and then it is deleted only if it is merged. Prints {"path"}.
#
# This script does not take git-wt's command line. git-wt-sh-compat.sh wraps it to do that.
#
# --repo is any folder in the repo to work in (the same as `git -C <folder>`; default: the current folder). --base is what the
# new branch starts from (a branch, tag or commit; default: the current commit). --path is where the worktree goes (create) or
# which worktree to remove (remove).
#
# Examples:
#   git-wt.sh create --branch card-001 --path ../repo-card-001 --base main
#   git-wt.sh list
#   git-wt.sh remove --path ../repo-card-001

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/repo-root.sh"

die() { echo "git-wt.sh: $*" >&2; exit 1; }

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

action=$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')
[ $# -gt 0 ] && shift
repo=. branch='' base=HEAD path='' delete_branch=0
while [ $# -gt 0 ]; do
    case $1 in
        --repo | --branch | --base | --path)
            [ $# -ge 2 ] || die "$1 needs a value"
            case $1 in --repo) repo=$2 ;; --branch) branch=$2 ;; --base) base=$2 ;; --path) path=$2 ;; esac
            shift
            ;;
        --delete-branch) delete_branch=1 ;;
        *) die "unknown option '$1'" ;;
    esac
    shift
done
command -v jq >/dev/null 2>&1 || die 'jq not on PATH'
repo_dir=$(normalize_path "$repo")

# Every worktree as a JSON array (see the usage above).
worktree_list() {
    git -C "$repo_dir" worktree list --porcelain | jq -R -s -c '
        split("\n\n") | map(select(length > 0)) | to_entries | map(
            .key as $i | (.value | split("\n")) as $l
            | { path: (first($l[] | select(startswith("worktree ")) | .[9:])),
                head: (first($l[] | select(startswith("HEAD ")) | .[5:]) // null),
                branch: (first($l[] | select(startswith("branch refs/heads/")) | .[18:]) // null),
                isMain: ($i == 0) })'
}

add_worktree() {
    [ -n "$branch" ] && [ -n "$path" ] || die 'create needs --branch and --path'
    local worktree_path hook
    worktree_path=$(normalize_path "$path" "$repo_dir")
    git -C "$repo_dir" worktree add -q -b "$branch" "$worktree_path" "$base" >/dev/null || die "git worktree add failed"
    hook="$(git -C "$repo_dir" rev-parse --show-toplevel)/.orclite/hooks/post-worktree-create.sh"
    if [ -f "$hook" ]; then
        # The hook runs in the new worktree and takes no arguments. Its output goes to stderr, so it never mixes with what
        # this script prints.
        (cd "$worktree_path" && bash "$hook") >&2
        local rc=$?
        [ $rc -eq 0 ] || die "post-worktree-create.sh failed (exit $rc)"
    fi
    jq -n -c --arg branch "$branch" --arg path "$worktree_path" '{branch: $branch, path: $path}'
}

remove_worktree() {
    [ -n "$path" ] || die 'remove needs --path'
    local full found
    full=$(normalize_path "$path" "$repo_dir")
    found=$(worktree_list | jq -c --arg p "$full" 'map(select(.path == $p)) | first // empty')
    [ -n "$found" ] || die "$full is not a worktree of this repo"
    git -C "$repo_dir" worktree remove "$full" >/dev/null || die "git worktree remove failed"
    if [ "$delete_branch" = 1 ]; then
        local wt_branch
        wt_branch=$(printf '%s' "$found" | jq -r '.branch // empty')
        if [ -n "$wt_branch" ]; then git -C "$repo_dir" branch -d "$wt_branch" >/dev/null || die "git branch -d failed"; fi
    fi
    jq -n -c --arg path "$full" '{path: $path}'
}

case $action in
    create) add_worktree ;;
    list) worktree_list ;;
    remove) remove_worktree ;;
    *) die 'usage: git-wt.sh <create|list|remove> [options]' ;;
esac
