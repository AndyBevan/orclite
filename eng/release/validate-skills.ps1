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

. (Join-Path $PSScriptRoot 'frontmatter.ps1')

$problems = [System.Collections.Generic.List[string]]::new()
function Add-Problem([string]$Skill, [string]$Text) { $problems.Add("${Skill}: $Text") }

$KebabCase = '^[a-z0-9]+(-[a-z0-9]+)*$'
$SemVer = '^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$'
$ReleaseTag = '^v(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$'
$MaxNameLength = 64

# --- Checks on one skill. Each reports problems with Add-Problem and does nothing else. ---

function Test-SkillName([string]$Skill, [hashtable]$Frontmatter) {
    $name = $Frontmatter['name']
    if (-not $name) { Add-Problem $Skill 'name is missing or empty'; return }
    if ($name -cnotmatch $KebabCase) { Add-Problem $Skill "name '$name' is not kebab-case" }
    if ($name.Length -gt $MaxNameLength) { Add-Problem $Skill "name is $($name.Length) characters (max $MaxNameLength)" }
    if ($name -cne $Skill) { Add-Problem $Skill "name '$name' does not match the folder name" }
}

function Test-SkillDescription([string]$Skill, [hashtable]$Frontmatter) {
    if (-not $Frontmatter['description']) { Add-Problem $Skill 'description is missing or empty' }
}

# Returns the version when it is valid, otherwise $null (after reporting why).
function Test-SkillVersion([string]$Skill, [hashtable]$Frontmatter) {
    $version = $Frontmatter['metadata.version']
    if (-not $version) { Add-Problem $Skill 'metadata.version is missing'; return $null }
    if ($version -notmatch $SemVer) { Add-Problem $Skill "metadata.version '$version' is not X.Y.Z"; return $null }
    $version
}

# Runs every check on one skill folder. Returns the skill's valid version, or $null.
function Test-Skill([System.IO.DirectoryInfo]$Dir) {
    $skill = $Dir.Name
    $file = Join-Path $Dir.FullName 'SKILL.md'
    if (-not (Test-Path $file)) { Add-Problem $skill 'SKILL.md is missing'; return $null }

    try { $frontmatter = Get-Frontmatter $file }
    catch { Add-Problem $skill "SKILL.md frontmatter: $($_.Exception.Message)"; return $null }
    if ($null -eq $frontmatter) { Add-Problem $skill 'SKILL.md has no frontmatter (--- ... ---)'; return $null }

    Test-SkillName $skill $frontmatter
    Test-SkillDescription $skill $frontmatter
    Test-SkillVersion $skill $frontmatter
}

# --- Checks across skills and against the release tag. ---

# $Versions maps skill name to version. Reports when the skills do not all share one. Returns the distinct versions.
function Test-VersionsAgree([hashtable]$Versions) {
    $distinct = @($Versions.Values | Select-Object -Unique)
    if ($distinct.Count -gt 1) {
        $list = ($Versions.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ', '
        $problems.Add("skills: versions differ ($list)")
    }
    $distinct
}

function Test-ReleaseTag([string]$ReleaseTagName, [string[]]$SkillVersions) {
    if ($ReleaseTagName -cnotmatch $ReleaseTag) { $problems.Add("tag: '$ReleaseTagName' is not of the form vX.Y.Z"); return }
    if ($SkillVersions.Count -eq 1 -and $ReleaseTagName -cne "v$($SkillVersions[0])") {
        $problems.Add("tag: '$ReleaseTagName' does not match the skills' version $($SkillVersions[0])")
    }
}

function Write-ResultAndExit([int]$SkillCount, [string[]]$SkillVersions) {
    if ($problems) {
        $problems | ForEach-Object { Write-Host "FAIL $_" }
        Write-Host "validate-skills: FAILED ($($problems.Count) problem(s))"
        exit 1
    }
    $tagNote = if ($Tag) { ", tag $Tag" }
    Write-Host "validate-skills: OK ($SkillCount skills, version $($SkillVersions[0])$tagNote)"
    exit 0
}

# --- Run. ---

$skillDirs = @(Get-ChildItem (Join-Path $Root 'skills') -Directory -ErrorAction SilentlyContinue | Sort-Object Name)
if (-not $skillDirs) { $problems.Add("skills: no skill folders found under $Root") }

$versions = @{}
foreach ($dir in $skillDirs) {
    $version = Test-Skill $dir
    if ($version) { $versions[$dir.Name] = $version }
}

$distinctVersions = Test-VersionsAgree $versions
if ($Tag) { Test-ReleaseTag $Tag $distinctVersions }
Write-ResultAndExit $skillDirs.Count $distinctVersions
