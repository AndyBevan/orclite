#!/usr/bin/env bash
# Installs the orchestration kit into a repo and sets up Backlog.md. Existing files are left alone. The sh twin of install.ps1.
# Usage: install.sh <path-to-repo> [--project-name <name>] [--flavor sh|ps1]
# Needs the `backlog` CLI on PATH (and jq, which the installed sh scripts use). Statuses are To Do / In Progress / Done; ids
# are CARD-001; drafts are backlog/drafts.
#
# A repo gets one flavour of the scripts (default sh), laid out the same either way: a *.ps1 file is installed only for
# --flavor ps1, a *.sh file only for --flavor sh. Everything else (docs, config) is installed as it is, and shows both flavours.

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
shopt -u patsub_replacement 2>/dev/null
die() { echo "FAIL: $*" >&2; exit 1; }

# Sets target, project and flavor from the arguments, and checks them.
parse_args() {
    target='' project='' flavor=sh
    while [ $# -gt 0 ]; do
        case $1 in
            --project-name | --flavor)
                [ $# -ge 2 ] || die "$1 needs a value"
                if [ "$1" = --flavor ]; then flavor=$2; else project=$2; fi
                shift
                ;;
            -*) die "unknown option '$1'" ;;
            *) [ -z "$target" ] || die 'only one target repo may be given'; target=$1 ;;
        esac
        shift
    done
    [ -n "$target" ] || die 'usage: install.sh <path-to-repo> [--project-name <name>] [--flavor sh|ps1]'
    case $flavor in sh | ps1) ;; *) die "--flavor must be sh or ps1, not '$flavor'" ;; esac
    [ -d "$target" ] || die "no such folder: $target"
    target=$(cd "$target" && pwd)
    [ -n "$project" ] || project=$(basename "$target")
}

# A script is installed only if it is the chosen flavour's; everything else is installed.
wanted() {
    case $1 in
        *.ps1 | *.sh) [[ $1 == *."$flavor" ]] ;;
        *) return 0 ;;
    esac
}

# Copies the kit's files into the target, leaving any file that is already there.
copy_files() {
    local src="$dir/files" file destrel dest
    while IFS= read -r file; do
        destrel=${file#"$src"/}
        wanted "$destrel" || continue
        dest="$target/$destrel"
        if [ -e "$dest" ]; then echo "skip  $destrel (exists)"; continue; fi
        mkdir -p "$(dirname "$dest")"
        cp "$file" "$dest"
        case $destrel in *.sh) chmod +x "$dest" ;; esac
        echo "added $destrel"
    done < <(find "$src" -type f | sort)
}

# Runs `backlog init` in the target, then puts the kit's config.yml over the one it wrote.
init_backlog() {
    local config="$target/backlog/config.yml" text
    if [ -e "$config" ]; then echo 'skip  backlog/config.yml (exists)'; return 0; fi
    command -v backlog >/dev/null 2>&1 || die 'backlog CLI not on PATH'
    [ -r "$dir/backlog-config.yml" ] || die "cannot read $dir/backlog-config.yml"
    (
        cd "$target" || exit 1
        # No agent-instruction block: Backlog.md's "read the overview first" text costs every session.
        backlog init "$project" --defaults --task-prefix card --zero-padded-ids 3 --integration-mode cli --agent-instructions none --install-claude-agent false --check-branches false --include-remote false --bypass-git-hooks false --auto-open-browser false >/dev/null || die 'backlog init failed'
        # `backlog init` cannot set statuses or types, so the template goes over its config.yml.
        IFS= read -r -d '' text < "$dir/backlog-config.yml"
        printf '%s' "${text//\{\{PROJECT\}\}/$project}" > "$config"
        git reset -q 2>/dev/null   # the backlog CLI stages files it writes
    ) || exit 1
    echo 'added backlog/config.yml'
}

parse_args "$@"
copy_files
init_backlog
if [ "$flavor" = sh ]; then hook=post-worktree-create.sh; else hook=post-worktree-create.ps1; fi
echo "Done. Edit .orchestration/orchestration-config.json (conventionsFile, mode) and .orchestration/$hook for this repo."
