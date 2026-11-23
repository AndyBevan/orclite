<#
.SYNOPSIS
    Tag the release commit with an annotated vX.Y.Z and push the tag. Pushing the tag starts the release workflow.
.DESCRIPTION
    Reads the version from the skills (they must all agree), checks the working tree is clean and HEAD is the commit
    bump.ps1 made, tags HEAD `v<version>` and pushes that tag. With -NoPush it only makes the tag.
.EXAMPLE
    pwsh eng/release/tag.ps1
#>
#requires -Version 7.3
param(
    # The repo root (holds skills/).
    [string]$Root = (Split-Path $PSScriptRoot -Parent | Split-Path -Parent),
    [string]$Remote = 'origin',
    [switch]$NoPush
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'frontmatter.ps1')

# The one version the skills share. Throws if they differ or one is missing.
function Get-SkillsVersion {
    $versions = Get-ChildItem (Join-Path $Root 'skills') -Directory | ForEach-Object { (Get-Frontmatter (Join-Path $_.FullName 'SKILL.md'))['metadata.version'] }
    $distinct = @($versions | Select-Object -Unique)
    if ($distinct.Count -ne 1 -or -not $distinct[0]) { throw "The skills do not share one version ($($versions -join ', ')). Run validate-skills.ps1." }
    $distinct[0]
}

if (git -C $Root status --porcelain) { throw 'The working tree is not clean.' }

$tag = "v$(Get-SkillsVersion)"
$subject = git -C $Root log -1 --format=%s
if ($subject -ne "Release $tag") { throw "HEAD is '$subject', not 'Release $tag'. Run bump.ps1 first, and tag straight after." }
if (git -C $Root tag --list $tag) { throw "Tag $tag already exists." }

git -C $Root tag -a $tag -m $tag
if ($LASTEXITCODE -ne 0) { throw "git tag $tag failed" }
Write-Host "Tagged $tag"

if ($NoPush) { Write-Host "Not pushed. Push with: git push $Remote $tag"; return }
git -C $Root push $Remote $tag
if ($LASTEXITCODE -ne 0) { throw "git push $Remote $tag failed" }
Write-Host "Pushed $tag. The release workflow runs on GitHub."
