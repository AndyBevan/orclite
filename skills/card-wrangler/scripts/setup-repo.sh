#!/usr/bin/env bash
# Sets a repo up to use orclite, after the skills are installed (for example with `npx skills add`): creates .orclite/
# from the templates and sets up Backlog.md. Existing files are left alone. The sh twin of setup-repo.ps1.
# Usage: <skill>/scripts/setup-repo.sh [--target <repo>] [--project-name <name>] [--flavor sh|ps1]      (target defaults to the current repo)
# Needs the `backlog` CLI on PATH (and jq, which the sh scripts use). Statuses are To Do / In Progress / Done; ids are CARD-001;
# drafts are backlog/drafts.
#
# Both flavors of the scripts are installed with the skills. --flavor says which one the repo's own hooks in .orclite/hooks/
# are written in (post-worktree-create and pre-push-check): sh (default) or ps1. The config.json is the same.

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
templates="$dir/../templates"
shopt -u patsub_replacement 2>/dev/null
die() { echo "FAIL: $*" >&2; exit 1; }

# Sets target, project and flavor from the arguments, and checks them.
parse_args() {
    target='' project='' flavor=sh
    while [ $# -gt 0 ]; do
        case $1 in
            --target | --project-name | --flavor)
                [ $# -ge 2 ] || die "$1 needs a value"
                case $1 in --target) target=$2 ;; --project-name) project=$2 ;; --flavor) flavor=$2 ;; esac
                shift
                ;;
            *) die "unknown argument '$1'" ;;
        esac
        shift
    done
    [ -n "$target" ] || target=$(git rev-parse --show-toplevel 2>/dev/null) || true
    [ -n "$target" ] || die 'Not inside a git repo; pass --target <repo>'
    case $flavor in sh | ps1) ;; *) die "--flavor must be sh or ps1, not '$flavor'" ;; esac
    [ -d "$target" ] || die "no such folder: $target"
    target=$(cd "$target" && pwd)
    [ -n "$project" ] || project=$(basename "$target")
}

# Copies the repo's own files from the templates into .orclite/, leaving any file that is already there.
copy_templates() {
    local file rel dest
    for file in config.json "post-worktree-create.$flavor" "pre-push-check.$flavor"; do
        case $file in config.json) rel=$file ;; *) rel="hooks/$file" ;; esac
        dest="$target/.orclite/$rel"
        if [ -e "$dest" ]; then echo "skip  .orclite/$rel (exists)"; continue; fi
        mkdir -p "$(dirname "$dest")"
        cp "$templates/$file" "$dest"
        case $file in *.sh) chmod +x "$dest" ;; esac
        echo "added .orclite/$rel"
    done
}

# Runs `backlog init` in the target, then puts orclite's config.yml over the one it wrote.
init_backlog() {
    local config="$target/backlog/config.yml" text
    if [ -e "$config" ]; then echo 'skip  backlog/config.yml (exists)'; return 0; fi
    command -v backlog >/dev/null 2>&1 || die 'backlog CLI not on PATH. Install it with: npm i -g backlog.md, bun add -g backlog.md or brew install backlog-md (see https://github.com/MrLesk/Backlog.md)'
    [ -r "$templates/backlog-config.yml" ] || die "cannot read $templates/backlog-config.yml"
    (
        cd "$target" || exit 1
        # No agent-instruction block: Backlog.md's "read the overview first" text costs every session.
        backlog init "$project" --defaults --task-prefix card --zero-padded-ids 3 --integration-mode cli --agent-instructions none --install-claude-agent false --check-branches false --include-remote false --bypass-git-hooks false --auto-open-browser false >/dev/null || die 'backlog init failed'
        # `backlog init` cannot set statuses or types, so the template goes over its config.yml.
        IFS= read -r -d '' text < "$templates/backlog-config.yml"
        printf '%s' "${text//\{\{PROJECT\}\}/$project}" > "$config"
        git reset -q 2>/dev/null   # the backlog CLI stages files it writes
    ) || exit 1
    echo 'added backlog/config.yml'
}

parse_args "$@"
if [ ! -e "$target/backlog/config.yml" ]; then command -v backlog >/dev/null 2>&1 || die 'backlog CLI not on PATH. Install it with: npm i -g backlog.md, bun add -g backlog.md or brew install backlog-md (see https://github.com/MrLesk/Backlog.md)'; fi
copy_templates
init_backlog
echo "Done. Edit .orclite/config.json (conventionsFile, workflowMode) and .orclite/hooks/post-worktree-create.$flavor for this repo."
