#!/usr/bin/env bash
# Launch and manage one background worker per Backlog.md task (card), on Claude or Codex. The sh twin of wrangle.ps1.
#
# Reads 'agent' ('claude' or 'codex'; default 'claude') from .orclite/config.json and runs
# wrangle-claude.sh or wrangle-codex.sh with the same arguments. The task is given by id: CARD-40, card-040 or 40.
# See those scripts for what each verb does.
#
# Usage: wrangle.sh <start|attach|logs|stop|done|resume|clean> [<task>] [--message <text>] [--orchestrator <name>] [--dry-run]
#
# Examples:
#   wrangle.sh start CARD-40
#   wrangle.sh logs card-040

case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) echo "FAIL: on Windows use wrangle.ps1 (run it with pwsh); the sh launcher cannot find the calling Claude session under Git Bash." >&2; exit 1 ;;
esac

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/repo-root.sh"
config="$(get_repo_root || exit 1)/.orclite/config.json"

die() { echo "FAIL: $*" >&2; exit 1; }

command -v jq >/dev/null 2>&1 || die 'jq not on PATH (the sh scripts need jq to read JSON)'
[ -f "$config" ] || die "config not found: $config"
agent=$(jq -r '.agent // "claude"' "$config") || die "could not read $config"
case $agent in
    claude | codex) ;;
    *) die "config.json 'agent' must be 'claude' or 'codex', got '$agent'" ;;
esac

exec "$dir/wrangle-$agent.sh" "$@"
