# Sets a repo up to use orclite, after the skills are installed (for example with `npx skills add`): creates .orclite/
# from the templates and sets up Backlog.md. Existing files are left alone.
# Usage: pwsh <skill>/scripts/setup-repo.ps1 [-Target <repo>] [-ProjectName name] [-Flavor ps1|sh]      (Target defaults to the current repo)
# Needs the `backlog` CLI on PATH. Statuses are To Do / In Progress / Done; ids are CARD-001; drafts are backlog/drafts.
#
# Both flavors of the scripts are installed with the skills. -Flavor says which one the repo's own hooks in .orclite/hooks/
# are written in (post-worktree-create and pre-push-check): ps1 (default) or sh. The config.json is the same.
param(
    [string]$Target = (git rev-parse --show-toplevel 2>$null),
    [string]$ProjectName,
    [ValidateSet('ps1', 'sh')][string]$Flavor = 'ps1'
)

$ErrorActionPreference = 'Stop'
if (-not $Target) { throw 'Not inside a git repo; pass -Target <repo>' }
$Target = (Resolve-Path $Target).Path
if (-not $ProjectName) { $ProjectName = Split-Path $Target -Leaf }
$PSNativeCommandArgumentPassing = 'Standard'
$templates = Join-Path $PSScriptRoot '../templates'
if (-not (Test-Path (Join-Path $Target 'backlog/config.yml')) -and -not (Get-Command backlog -ErrorAction SilentlyContinue)) { throw 'backlog CLI not on PATH. Install it with: npm i -g backlog.md (see https://github.com/MrLesk/Backlog.md)' }

foreach ($file in 'config.json', "post-worktree-create.$Flavor", "pre-push-check.$Flavor") {
    $rel = if ($file -eq 'config.json') { $file } else { "hooks/$file" }
    $dest = Join-Path $Target ".orclite/$rel"
    if (Test-Path $dest) { Write-Host "skip  .orclite/$rel (exists)"; continue }
    New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
    Copy-Item (Join-Path $templates $file) $dest
    Write-Host "added .orclite/$rel"
}

$config = Join-Path $Target 'backlog/config.yml'
if (Test-Path $config) {
    Write-Host 'skip  backlog/config.yml (exists)'
} else {
    if (-not (Get-Command backlog -ErrorAction SilentlyContinue)) { throw 'backlog CLI not on PATH. Install it with: npm i -g backlog.md (see https://github.com/MrLesk/Backlog.md)' }
    Push-Location $Target
    try {
        # No agent-instruction block: Backlog.md's "read the overview first" text costs every session.
        backlog init $ProjectName --defaults --task-prefix card --zero-padded-ids 3 --integration-mode cli --agent-instructions none --install-claude-agent false --check-branches false --include-remote false --bypass-git-hooks false --auto-open-browser false | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'backlog init failed' }
        # `backlog init` cannot set statuses or types, so the template goes over its config.yml.
        $text = (Get-Content (Join-Path $templates 'backlog-config.yml') -Raw).Replace('{{PROJECT}}', $ProjectName)
        [IO.File]::WriteAllText((Resolve-Path $config), $text, [Text.UTF8Encoding]::new($false))
        git reset -q 2>$null   # the backlog CLI stages files it writes
        Write-Host 'added backlog/config.yml'
    }
    finally { Pop-Location }
}
Write-Host "Done. Edit .orclite/config.json (conventionsFile, workflowMode) and .orclite/hooks/post-worktree-create.$Flavor for this repo."
