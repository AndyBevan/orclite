<#
.SYNOPSIS
    Join the notes in .changes/<tag>/ into one markdown file, a bullet each, for the GitHub release body.
.EXAMPLE
    pwsh eng/release/notes-build.ps1 -Tag v0.3.0 -OutFile notes.md
#>
#requires -Version 7.3
param(
    # The release tag, vX.Y.Z.
    [Parameter(Mandatory)][string]$Tag,
    [Parameter(Mandatory)][string]$OutFile,
    # The repo root.
    [string]$Root = (Split-Path $PSScriptRoot -Parent | Split-Path -Parent)
)

$ErrorActionPreference = 'Stop'

$dir = Join-Path $Root ".changes/$Tag"
$bullets = @(
    if (Test-Path $dir) {
        foreach ($file in Get-ChildItem $dir -Filter '*.md' | Sort-Object Name) {
            $text = "$(Get-Content $file -Raw)".Trim() -replace "`r`n", "`n"
            if (-not $text) { continue }
            # A note that is already a list is kept as it is; anything else becomes one bullet.
            if ($text.StartsWith('- ')) { $text } else { '- ' + ($text -replace "`n(?=.)", "`n  ") }
        }
    }
)
$body = $bullets ? ($bullets -join "`n") : 'No release notes.'
Set-Content $OutFile $body
