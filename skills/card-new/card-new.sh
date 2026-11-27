#!/usr/bin/env bash
# Creates a card (a Backlog.md task) from card-template.md. The sh twin of card-new.ps1.
#
# Usage: card-new.sh --title <text> [--type <type>] [--description <markdown>] [--ac <criterion>]... [--model <name>]
#                    [--repo <name|owner/name>] [--dep <card>]... [--draft] [--repo-root <dir>]
#
# Backlog.md does the numbering (DRAFT-NNN for a draft, CARD-NNN for a task) and the file name. A card is created active by
# default; pass --draft to create a draft the user promotes later. This script supplies the description layout and the
# repo's flags. Run it from anywhere; it works on the repo it lives in. Repeat --ac and --dep for more than one.
# --description is markdown (Intent, Scope, Open Questions); it defaults to the template, whose guidance text must then be
# replaced.
#
# Example:
#   card-new.sh --title "Add retry to scan runs" --description "$text" --ac "A failed scan is retried once" --model haiku --dep CARD-040

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/repo-root.sh"
die() { echo "card-new.sh: $*" >&2; exit 1; }

# Sets title, type, description, have_description, model, draft, repo_root, acs and deps from the arguments.
parse_args() {
    title='' type=card description='' have_description=0 model='' repo='' draft=0 repo_root=
    acs=() deps=()
    while [ $# -gt 0 ]; do
        case $1 in
            --draft) draft=1 ;;
            --title | --type | --description | --ac | --model | --repo | --dep | --repo-root)
                [ $# -ge 2 ] || die "$1 needs a value"
                case $1 in
                    --title) title=$2 ;;
                    --type) type=$2 ;;
                    --description) description=$2; have_description=1 ;;
                    --ac) acs+=("$2") ;;
                    --model) model=$2 ;;
                    --repo) repo=$2 ;;
                    --dep) deps+=("$2") ;;
                    --repo-root) repo_root=$2 ;;
                esac
                shift
                ;;
            *) die "unknown option '$1'" ;;
        esac
        shift
    done
    [ -n "$title" ] || die '--title is required'
}

# Sets description to the card template, which is the description when none is given.
use_template() {
    [ -r "$dir/card-template.md" ] || die "cannot read $dir/card-template.md"
    IFS= read -r -d '' description < "$dir/card-template.md"
}

# Sets cli to the backlog arguments that create the card.
build_cli() {
    local a d
    cli=(task create "$title" --type "$type" -d "$description")
    for a in ${acs[@]+"${acs[@]}"}; do cli+=(--ac "$a"); done
    for d in ${deps[@]+"${deps[@]}"}; do cli+=(--dep "$d"); done
    if [ $draft -eq 1 ]; then cli+=(--draft); fi
    if [ -n "$model" ]; then cli+=(-l "model-$model"); fi
    if [ -n "$repo" ]; then cli+=(-l "repo:$repo"); fi
}

parse_args "$@"
if [ $have_description -eq 0 ]; then use_template; fi
[ -n "$repo_root" ] || repo_root=$(get_repo_root) || exit 1
cd "$repo_root" || die "cannot go to $repo_root"
build_cli
exec backlog "${cli[@]}"
