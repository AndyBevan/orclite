<#
.SYNOPSIS
    Check the skills under skills/ before a release. Read-only; exit 1 if anything is wrong.
.DESCRIPTION
    Per skill: SKILL.md has frontmatter; `name` is kebab-case, at most 64 characters and the folder name; `description`
    is not empty; `metadata.version` is a plain X.Y.Z, the same in every skill. With -Tag, the tag must be v + that version.
    All problems are reported in one run.
.EXAMPLE
    pwsh eng/release/validate-skills.ps1 -Tag v0.1.0
#>
#requires -Version 7.3
param(
    # The repo root (holds skills/).
    [string]$Root = (Split-Path $PSScriptRoot -Parent | Split-Path -Parent),
    # A release tag to check against the skills' version, e.g. v0.1.0.
    [string]$Tag
)

$problems = [System.Collections.Generic.List[string]]::new()
function Add-Problem([string]$Skill, [string]$Text) { $problems.Add("${Skill}: $Text") }

# Unquote a frontmatter value.
function ConvertFrom-Scalar([string]$Value) {
    $v = $Value.Trim()
    if ($v -match '^"(.*)"$' -or $v -match "^'(.*)'$") { $v = $Matches[1] }
    $v.Trim()
}

$semver = '^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$'
$versions = @{}
$skillDirs = @(Get-ChildItem (Join-Path $Root 'skills') -Directory -ErrorAction SilentlyContinue | Sort-Object Name)
if (-not $skillDirs) { $problems.Add("skills: no skill folders found under $Root") }

foreach ($dir in $skillDirs) {
    $skill = $dir.Name
    $file = Join-Path $dir.FullName 'SKILL.md'
    if (-not (Test-Path $file)) { Add-Problem $skill 'SKILL.md is missing'; continue }

    # Frontmatter: the lines between the first two --- lines.
    $lines = @(Get-Content $file)
    $end = if ($lines.Count -gt 1 -and $lines[0].TrimEnd() -eq '---') { 1..($lines.Count - 1) | Where-Object { $lines[$_].TrimEnd() -eq '---' } | Select-Object -First 1 }
    if (-not $end) { Add-Problem $skill 'SKILL.md has no frontmatter (--- ... ---)'; continue }

    # Top-level `key: value` lines, plus `version` under `metadata:`.
    $fm = @{}; $inMeta = $false
    foreach ($line in @(if ($end -gt 1) { $lines[1..($end - 1)] })) {
        if ($line -match '^(\w[\w-]*):\s*(.*)$') {
            $inMeta = $Matches[1] -eq 'metadata'
            $fm[$Matches[1]] = ConvertFrom-Scalar $Matches[2]
        }
        elseif ($inMeta -and $line -match '^\s+version:\s*(.*)$') { $fm['metadata.version'] = ConvertFrom-Scalar $Matches[1] }
    }

    $name = $fm['name']
    if (-not $name) { Add-Problem $skill 'name is missing or empty' }
    else {
        if ($name -cnotmatch '^[a-z0-9]+(-[a-z0-9]+)*$') { Add-Problem $skill "name '$name' is not kebab-case" }
        if ($name.Length -gt 64) { Add-Problem $skill "name is $($name.Length) characters (max 64)" }
        if ($name -cne $skill) { Add-Problem $skill "name '$name' does not match the folder name" }
    }
    if (-not $fm['description']) { Add-Problem $skill 'description is missing or empty' }

    $version = $fm['metadata.version']
    if (-not $version) { Add-Problem $skill 'metadata.version is missing' }
    elseif ($version -notmatch $semver) { Add-Problem $skill "metadata.version '$version' is not X.Y.Z" }
    else { $versions[$skill] = $version }
}

$distinct = @($versions.Values | Select-Object -Unique)
if ($distinct.Count -gt 1) {
    $list = ($versions.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ', '
    $problems.Add("skills: versions differ ($list)")
}

if ($Tag) {
    if ($Tag -cnotmatch '^v(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$') { $problems.Add("tag: '$Tag' is not of the form vX.Y.Z") }
    elseif ($distinct.Count -eq 1 -and $Tag -cne "v$($distinct[0])") { $problems.Add("tag: '$Tag' does not match the skills' version $($distinct[0])") }
}

if ($problems) {
    $problems | ForEach-Object { Write-Host "FAIL $_" }
    Write-Host "validate-skills: FAILED ($($problems.Count) problem(s))"
    exit 1
}
Write-Host "validate-skills: OK ($($skillDirs.Count) skills, version $($distinct[0])$(if ($Tag) { ", tag $Tag" }))"
exit 0
