<#
.SYNOPSIS
    Check the repo is ready to release. Changes nothing: no version bump, no commit, no tag.
.DESCRIPTION
    1. Runs validate-skills.ps1.
    2. Runs validate-line-endings.ps1.
    3. Checks that `npx skills add <repo> --list` finds every skill folder.
    Run it any time, and again before tagging a release.
.EXAMPLE
    pwsh eng/release/pre-release.ps1
#>
#requires -Version 7.3
param(
    # The repo root (holds skills/).
    [string]$Root = (Split-Path $PSScriptRoot -Parent | Split-Path -Parent)
)

$ErrorActionPreference = 'Stop'

function Assert-ValidSkills {
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'validate-skills.ps1') -Root $Root
    if ($LASTEXITCODE -ne 0) { throw 'validate-skills.ps1 failed' }
}

# `npx skills add <repo> --list` must name every skill folder.
function Assert-NpxFindsSkills {
    if (-not (Get-Command npx -ErrorAction SilentlyContinue)) { throw 'npx is not on PATH' }
    $skills = @(Get-ChildItem (Join-Path $Root 'skills') -Directory)
    $output = & npx --yes skills add $Root --list 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { throw "npx skills add --list failed:`n$output" }
    # The listing puts each skill name on its own line, indented four spaces after the box character.
    $listed = @([regex]::Matches($output, '(?m)^\S+ {4}([a-z0-9-]+)\s*$') | ForEach-Object { $_.Groups[1].Value })
    if (-not $listed) { throw "Could not read the skill names from npx skills add --list (did its output format change?):`n$output" }
    $missing = @($skills.Name | Where-Object { $_ -notin $listed })
    $extra = @($listed | Where-Object { $_ -notin $skills.Name })
    if ($missing -or $extra) { throw "npx skills add --list differs from skills/. Missing: $($missing -join ', '). Unexpected: $($extra -join ', ')" }
    Write-Host "npx skills finds all $($skills.Count) skills"
}

function Assert-LineEndings {
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'validate-line-endings.ps1') -Root $Root
    if ($LASTEXITCODE -ne 0) { throw 'validate-line-endings.ps1 failed' }
}

Assert-ValidSkills
Assert-LineEndings
Assert-NpxFindsSkills
Write-Host 'pre-release: OK'
