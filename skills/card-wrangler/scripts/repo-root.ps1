# Dot-source it, do not run it. The one place that finds the repo root. The skills are installed inside the repo
# (npx skills add --copy), so the repo is the git top-level of this file's folder.
function Get-RepoRoot {
    $top = git -C $PSScriptRoot rev-parse --show-toplevel 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $top) { throw "$PSScriptRoot is not inside a git repo. Install the skills inside the repo with --copy." }
    [IO.Path]::GetFullPath($top)
}
