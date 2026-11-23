#!/usr/bin/env bash
# List the remote branches already merged into the main branch, and with --apply delete them. The sh twin of
# slice-clean-remote.ps1.
#
# Usage: slice-clean-remote.sh [--remote <name>] [--apply]
#
# Fetches the remote (default origin), then lists every remote branch that is fully merged into <remote>/<main>
# (orchestration-config.json 'mainBranch', default main), except main itself. Report-only unless --apply is given. A branch
# with no commits of its own counts as merged, so run it without --apply first. Local branches and worktrees are not touched.
#
# Examples:
#   slice-clean-remote.sh
#   slice-clean-remote.sh --apply

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/slice-common.sh"

remote=origin
apply=0
while [ $# -gt 0 ]; do
    case $1 in
        --remote) [ $# -ge 2 ] || fail '--remote needs a value'; remote=$2; shift ;;
        --apply) apply=1 ;;
        *) fail "unknown option '$1'" ;;
    esac
    shift
done

init_repo
config_check
main=$(main_branch)
git -C "$REPO" fetch -q --prune "$remote" || fail "could not fetch $remote"

fetch_url=$(git -C "$REPO" remote get-url "$remote")
push_url=$(git -C "$REPO" remote get-url --push "$remote")
if [ "$fetch_url" != "$push_url" ]; then fail "$remote must have matching fetch and push URLs (fetch $fetch_url, push $push_url)"; fi

main_tip=$(git -C "$REPO" rev-parse --verify -q "refs/remotes/$remote/$main")
[ -n "$main_tip" ] || fail "the main branch '$main' does not exist on $remote (orchestration-config.json mainBranch)"

# Never deleted: main, the remote's default branch, and any branch matching 'protectedBranches' in the config.
protected=$'\n'"$main"$'\n'HEAD$'\n'
default_ref=$(git -C "$REPO" symbolic-ref -q "refs/remotes/$remote/HEAD")
if [ -n "$default_ref" ]; then protected+=${default_ref#refs/remotes/$remote/}$'\n'; fi
# refs/remotes/<remote>/HEAD only exists after a clone, so also ask the remote itself.
while IFS= read -r line; do
    if [[ $line =~ ^ref:\ refs/heads/([^[:space:]]+)[[:space:]]+HEAD$ ]]; then protected+=${BASH_REMATCH[1]}$'\n'; fi
done < <(git -C "$REPO" ls-remote --symref "$remote" HEAD 2>/dev/null)
patterns=$(cfg '(.protectedBranches // []) | if type == "array" then .[] else . end')

merged=()
prefix="$remote/"
while IFS= read -r ref; do
    case $ref in "$prefix"*) ;; *) continue ;; esac
    name=${ref#"$prefix"}
    case $protected in *$'\n'"$name"$'\n'*) continue ;; esac
    skip=0
    while IFS= read -r pattern; do
        [ -n "$pattern" ] || continue
        # shellcheck disable=SC2053
        if [[ $name == $pattern ]]; then skip=1; break; fi
    done <<< "$patterns"
    [ $skip -eq 0 ] && merged+=("$name")
done < <(git -C "$REPO" branch -r --merged "$remote/$main" --format='%(refname:short)')

if [ ${#merged[@]} -eq 0 ]; then echo "no merged branches on $remote"; exit 0; fi
for branch in "${merged[@]}"; do echo "merged  $branch"; done
if [ $apply -eq 0 ]; then echo "${#merged[@]} merged branch(es); run with --apply to delete them"; exit 0; fi

# Each deletion is pinned to the tip that was reported, so a branch pushed to since is refused rather than lost, and its
# old tip is kept locally as refs/slice-clean-remote/<branch> first.
remote_main_tip=$(git -C "$REPO" ls-remote "$remote" "refs/heads/$main" | cut -f1)
if [ "$remote_main_tip" != "$main_tip" ]; then fail "$remote/$main changed during cleanup, run again"; fi
push_args=()
for branch in "${merged[@]}"; do
    tip=$(git -C "$REPO" rev-parse "refs/remotes/$remote/$branch")
    git -C "$REPO" update-ref "refs/slice-clean-remote/$branch" "$tip" || fail "could not keep a recovery ref for $branch (an existing refs/slice-clean-remote/ ref may conflict), nothing was deleted"
    push_args+=("--force-with-lease=refs/heads/$branch:$tip")
done
git -C "$REPO" push "$remote" --delete "${push_args[@]}" "${merged[@]}" || fail "could not delete the branches on $remote (a branch may have changed since the report, nothing was lost)"
echo "deleted ${#merged[@]} branch(es) on $remote"
echo "restore one with: git push $remote refs/slice-clean-remote/<branch>:refs/heads/<branch>"
