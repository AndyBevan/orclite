<#
.SYNOPSIS
    Turn on the repo's git hooks in eng/hooks for this clone (and its worktrees). Run once per clone.
.EXAMPLE
    pwsh eng/hooks/hooks-install.ps1
#>
#requires -Version 7.3
param(
    # Print what would be done and change nothing.
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

$gitDir = git -C $PSScriptRoot rev-parse --path-format=absolute --git-common-dir 2>$null
if ($LASTEXITCODE -ne 0) { Write-Warning 'Not a git checkout: git hooks not turned on.'; return }
$current = git -C $PSScriptRoot config core.hooksPath
if ($current -and $current -ne 'eng/hooks') { Write-Warning "core.hooksPath is already '$current': left as it is."; return }
$own = @(Get-ChildItem (Join-Path $gitDir 'hooks') -File -ErrorAction SilentlyContinue | Where-Object Extension -ne '.sample')
if (-not $current -and $own) { Write-Warning "You have hooks in .git/hooks ($($own.Name -join ', ')), which eng/hooks would replace: left as it is."; return }
if ($DryRun) { Write-Host 'would run: git config core.hooksPath eng/hooks'; return }
git -C $PSScriptRoot config core.hooksPath eng/hooks
if ($LASTEXITCODE -ne 0) { throw 'git config core.hooksPath failed' }
Write-Host 'git hooks on: core.hooksPath = eng/hooks'
