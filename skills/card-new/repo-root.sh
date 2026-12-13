# shellcheck shell=bash
# Source it, do not run it. The one place that finds the repo root. The skills are installed inside the repo
# (npx skills add --copy), so the repo is the git top-level of this file's folder.
get_repo_root() {
    local here top
    here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    top=$(git -C "$here" rev-parse --show-toplevel 2>/dev/null) && [ -n "$top" ] || {
        echo "$here is not inside a git repo. Install the skills inside the repo with --copy." >&2
        return 1
    }
    printf '%s\n' "$top"
}
