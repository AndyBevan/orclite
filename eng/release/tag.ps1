<#
.SYNOPSIS
    Tag the release commit with an annotated vX.Y.Z and push the tag. Pushing the tag starts the release workflow.
.DESCRIPTION
    Reads the version from the skills (they must all agree), checks the working tree is clean, the branch is -Branch
    (default main) and, unless -NoPush, HEAD is the same commit as <remote>/<branch>. Tags HEAD `v<version>` and pushes that
    tag. With -NoPush it only makes the tag.
.EXAMPLE
    pwsh eng/release/tag.ps1
#>
#requires -Version 7.3
param(
    # The repo root (holds skills/).
    [string]$Root = (Split-Path $PSScriptRoot -Parent | Split-Path -Parent),
    [string]$Remote = 'origin',
    # The branch releases are tagged on.
    [string]$Branch = 'main',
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

if (git -C $Root ls-files -- '.changes/unreleased/*.md') { throw 'There are unreleased notes in .changes/unreleased/. Run bump.ps1 first.' }

$tag = "v$(Get-SkillsVersion)"
$current = git -C $Root branch --show-current
if ($current -ne $Branch) { throw "On branch '$current', not '$Branch'. Releases are tagged on $Branch." }
if (-not $NoPush) {
    git -C $Root fetch -q $Remote $Branch
    if ($LASTEXITCODE -ne 0) { throw "git fetch $Remote $Branch failed" }
    if ((git -C $Root rev-parse HEAD) -ne (git -C $Root rev-parse FETCH_HEAD)) { throw "HEAD is not the same commit as $Remote/$Branch. Push (or pull) first." }
}
if (git -C $Root tag --list $tag) { throw "Tag $tag already exists." }

git -C $Root tag -a $tag -m $tag
if ($LASTEXITCODE -ne 0) { throw "git tag $tag failed" }
Write-Host "Tagged $tag"

if ($NoPush) { Write-Host "Not pushed. Push with: git push $Remote $tag"; return }
git -C $Root push $Remote $tag
if ($LASTEXITCODE -ne 0) { throw "git push $Remote $tag failed" }
Write-Host "Pushed $tag. The release workflow runs on GitHub."
