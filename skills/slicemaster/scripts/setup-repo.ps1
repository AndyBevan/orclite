# Installs the orchestration kit into a repo and sets up Backlog.md. Existing files are left alone.
# Usage: pwsh install.ps1 <path-to-repo> [-ProjectName name] [-Flavor ps1|sh]
# Needs the `backlog` CLI on PATH. Statuses are To Do / In Progress / Done; ids are CARD-001; drafts are backlog/drafts.
#
# A repo gets one flavour of the scripts (default ps1), laid out the same either way: a *.ps1 file is installed only for
# -Flavor ps1, a *.sh file only for -Flavor sh. Everything else (docs, config) is installed as it is, and shows both flavours.
param(
    [Parameter(Mandatory)][string]$Target,
    [string]$ProjectName = (Split-Path (Resolve-Path $Target) -Leaf),
    [ValidateSet('ps1', 'sh')][string]$Flavor = 'ps1'
)

$ErrorActionPreference = 'Stop'
$Target = (Resolve-Path $Target).Path
$PSNativeCommandArgumentPassing = 'Standard'

$src = Join-Path $PSScriptRoot 'files'
Get-ChildItem $src -Recurse -File -Force | ForEach-Object {
    $rel  = $_.FullName.Substring($src.Length + 1)
    # A script is installed only if it is the chosen flavour's.
    if ($_.Name -match '\.(ps1|sh)$' -and $Matches[1] -ne $Flavor) { return }
    $dest = Join-Path $Target $rel
    if (Test-Path $dest) { Write-Host "skip  $rel (exists)"; return }
    New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
    Copy-Item $_.FullName $dest
    Write-Host "added $rel"
}

$config = Join-Path $Target 'backlog/config.yml'
if (Test-Path $config) {
    Write-Host 'skip  backlog/config.yml (exists)'
} else {
    if (-not (Get-Command backlog -ErrorAction SilentlyContinue)) { throw 'backlog CLI not on PATH' }
    Push-Location $Target
    try {
        # No agent-instruction block: Backlog.md's "read the overview first" text costs every session.
        backlog init $ProjectName --defaults --task-prefix card --zero-padded-ids 3 --integration-mode cli --agent-instructions none --install-claude-agent false --check-branches false --include-remote false --bypass-git-hooks false --auto-open-browser false | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'backlog init failed' }
        # `backlog init` cannot set statuses or types, so the template goes over its config.yml.
        $text = (Get-Content (Join-Path $PSScriptRoot 'backlog-config.yml') -Raw).Replace('{{PROJECT}}', $ProjectName)
        [IO.File]::WriteAllText((Resolve-Path $config), $text, [Text.UTF8Encoding]::new($false))
        git reset -q 2>$null   # the backlog CLI stages files it writes
        Write-Host 'added backlog/config.yml'
    }
    finally { Pop-Location }
}
Write-Host "Done. Edit .orchestration/orchestration-config.json (conventionsFile, mode) and .orchestration/post-worktree-create.$Flavor for this repo."
