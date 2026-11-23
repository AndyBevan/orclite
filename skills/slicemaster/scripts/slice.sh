#!/usr/bin/env bash
# Launch and manage one background worker per Backlog.md task (card), on Claude or Codex. The sh twin of slice.ps1.
#
# Reads 'agent' ('claude' or 'codex'; default 'claude') from .orchestration/orchestration-config.json and runs
# slice-claude.sh or slice-codex.sh with the same arguments. The task is given by id: CARD-40, card-040 or 40.
# See those scripts for what each verb does.
#
# Usage: slice.sh <start|attach|logs|stop|done|resume|clean> [<task>] [--message <text>] [--orchestrator <name>] [--dry-run]
#
# Examples:
#   slice.sh start CARD-40
#   slice.sh logs card-040

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/repo-root.sh"
config="$(get_repo_root || exit 1)/.orchestration/orchestration-config.json"

die() { echo "FAIL: $*" >&2; exit 1; }

command -v jq >/dev/null 2>&1 || die 'jq not on PATH (the sh scripts need jq to read JSON)'
[ -f "$config" ] || die "config not found: $config"
agent=$(jq -r '.agent // "claude"' "$config") || die "could not read $config"
case $agent in
    claude | codex) ;;
    *) die "orchestration-config.json 'agent' must be 'claude' or 'codex', got '$agent'" ;;
esac

exec "$dir/slice-$agent.sh" "$@"
