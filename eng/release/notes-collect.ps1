<#
.SYNOPSIS
    Move the unreleased notes (.changes/unreleased/*.md) to .changes/vX.Y.Z/ and stage the move. Run by bump.ps1.
.EXAMPLE
    pwsh eng/release/notes-collect.ps1 -Version 0.3.0
#>
#requires -Version 7.3
param(
    # The version being released, X.Y.Z (no leading v).
    [Parameter(Mandatory)][string]$Version,
    # The repo root.
    [string]$Root = (Split-Path $PSScriptRoot -Parent | Split-Path -Parent)
)

$ErrorActionPreference = 'Stop'

$notes = @(git -C $Root ls-files -- '.changes/unreleased/*.md')
if (-not $notes) { Write-Host 'No unreleased notes.'; return }

$target = ".changes/v$Version"
if (git -C $Root tag --list "v$Version") { throw "v$Version is already released and there are unreleased notes: bump to a new version." }
$clash = @($notes | Where-Object { Test-Path (Join-Path $Root "$target/$(Split-Path $_ -Leaf)") })
if ($clash) { throw "Already in ${target}: $($clash -join ', '). Rename the note." }
New-Item -ItemType Directory (Join-Path $Root $target) -Force | Out-Null
foreach ($note in $notes) {
    git -C $Root mv -- $note "$target/$(Split-Path $note -Leaf)"
    if ($LASTEXITCODE -ne 0) { throw "git mv $note failed" }
}
Write-Host "Moved $($notes.Count) note(s) to $target"
