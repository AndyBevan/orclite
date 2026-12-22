<#
.SYNOPSIS
    Set a new version in every skill, validate, and make the release commit. Run it only when you are releasing.
.DESCRIPTION
    1. Refuses to run unless the working tree is clean.
    2. Sets `metadata.version` in every skills/*/SKILL.md to -Version (the only place a version is kept). A skill already at
       -Version is left alone.
    3. Runs validate-skills.ps1, then notes-collect.ps1 (moves .changes/unreleased/ to .changes/vX.Y.Z/). If either
       fails, the version change is undone.
    4. Commits the SKILL.md files and the moved notes as "Release vX.Y.Z"; if neither changed, commits nothing.
    It does not tag or push; tag.ps1 does that. With -DryRun it only shows each skill's version change, not the notes.
.EXAMPLE
    pwsh eng/release/bump.ps1 -Version 0.2.0
#>
#requires -Version 7.3
param(
    # The new version, X.Y.Z (no leading v).
    [Parameter(Mandatory)][string]$Version,
    # The repo root (holds skills/).
    [string]$Root = (Split-Path $PSScriptRoot -Parent | Split-Path -Parent),
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'frontmatter.ps1')

$SemVer = '^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$'
# The `version:` line indented under `metadata:`, keeping its quote style.
$VersionLine = [regex]::new('(?m)^(\s+version:\s*)(["'']?)[^"''\r\n]*\2[ \t]*$')

function Assert-CleanWorkingTree {
    if (git -C $Root status --porcelain) { throw 'The working tree is not clean. Commit or stash your changes first.' }
}

function Get-SkillFiles {
    Get-ChildItem (Join-Path $Root 'skills') -Directory | Sort-Object Name | ForEach-Object { Join-Path $_.FullName 'SKILL.md' }
}

# Writes the new version into one SKILL.md. Returns the version it had.
function Set-SkillVersion([string]$File, [string]$NewVersion) {
    $old = (Get-Frontmatter $File)['metadata.version']
    if (-not $old) { throw "$File has no metadata.version" }
    if ($old -eq $NewVersion -or $DryRun) { return $old }
    $text = Get-Content $File -Raw
    $new = $VersionLine.Replace($text, { param($m) $m.Groups[1].Value + $m.Groups[2].Value + $NewVersion + $m.Groups[2].Value }, 1)
    if ($new -ceq $text) { throw "Could not find the version line to change in $File" }
    [IO.File]::WriteAllText($File, $new, [Text.UTF8Encoding]::new($false))
    $old
}

function Undo-SkillChanges { git -C $Root checkout -- skills }

function Assert-ValidSkills {
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'validate-skills.ps1') -Root $Root
    if ($LASTEXITCODE -ne 0) { throw 'validate-skills.ps1 failed' }
}

if ($Version -notmatch $SemVer) { throw "Version '$Version' is not X.Y.Z" }
if (-not $DryRun) { Assert-CleanWorkingTree }

try {
    foreach ($file in Get-SkillFiles) {
        $old = Set-SkillVersion $file $Version
        Write-Host "$(Split-Path (Split-Path $file) -Leaf): $old -> $Version"
    }
    if ($DryRun) { Write-Host 'Dry run: nothing written or committed.'; return }
    Assert-ValidSkills
    & (Join-Path $PSScriptRoot 'notes-collect.ps1') -Version $Version -Root $Root
}
catch {
    if (-not $DryRun) { Undo-SkillChanges; Write-Host 'SKILL.md changes undone.' }
    throw
}

if (-not (git -C $Root status --porcelain -- skills .changes)) { Write-Host "Every skill is already at ${Version}: nothing to change or commit. Next: pwsh eng/release/tag.ps1"; return }
git -C $Root add -- skills
if ($LASTEXITCODE -ne 0) { throw 'git add failed' }
git -C $Root commit -q -m "Release v$Version"
if ($LASTEXITCODE -ne 0) { throw 'git commit failed (is user.name / user.email set?). The SKILL.md changes are still in the working tree.' }
Write-Host "Committed 'Release v$Version'. Next: pwsh eng/release/tag.ps1"
