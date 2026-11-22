<#
.SYNOPSIS
    List the remote branches already merged into the main branch, and with -Apply delete them.

.DESCRIPTION
    Fetches the remote, then lists every remote branch that is fully merged into <remote>/<main> (orchestration-config.json
    'mainBranch', default main), except main itself. Report-only unless -Apply is given. A branch with no commits of its
    own counts as merged, so run it without -Apply first. Local branches and worktrees are not touched.

.EXAMPLE
    slice-clean-remote.ps1
    slice-clean-remote.ps1 -Apply
#>
#requires -Version 7.3
param(
    # The git remote to clean.
    [string]$Remote = 'origin',

    # Delete the merged branches (without it, only list them).
    [switch]$Apply
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'slice-common.ps1')

Initialize-Repo
$main = Get-MainBranch
git -C $repo fetch -q --prune $Remote
if ($LASTEXITCODE -ne 0) { Fail "could not fetch $Remote" }

$fetchUrl = git -C $repo remote get-url $Remote
$pushUrl = git -C $repo remote get-url --push $Remote
if ($fetchUrl -ne $pushUrl) { Fail "$Remote must have matching fetch and push URLs (fetch $fetchUrl, push $pushUrl)" }

$mainTip = git -C $repo rev-parse --verify -q "refs/remotes/$Remote/$main"
if (-not $mainTip) { Fail "the main branch '$main' does not exist on $Remote (orchestration-config.json mainBranch)" }

# Never deleted: main, the remote's default branch, and any branch matching 'protectedBranches' in the config.
$protected = @($main, 'HEAD')
$default = git -C $repo symbolic-ref -q "refs/remotes/$Remote/HEAD"
if ($default) { $protected += $default -replace "^refs/remotes/$([regex]::Escape($Remote))/", '' }
# refs/remotes/<remote>/HEAD only exists after a clone, so also ask the remote itself.
foreach ($line in @(git -C $repo ls-remote --symref $Remote HEAD 2>$null)) {
    if ($line -match '^ref: refs/heads/(\S+)\s+HEAD$') { $protected += $Matches[1] }
}
$patterns = @(Get-ConfigValue (Get-Config) 'protectedBranches')

$prefix = "$Remote/"
$merged = @(git -C $repo branch -r --merged "$Remote/$main" --format='%(refname:short)' |
    Where-Object { $_.StartsWith($prefix) } |
    ForEach-Object { $_.Substring($prefix.Length) } |
    Where-Object { $name = $_; $name -notin $protected -and -not ($patterns | Where-Object { $name -like $_ }) })

if (-not $merged) { Write-Host "no merged branches on $Remote"; exit 0 }
foreach ($branch in $merged) { Write-Host "merged  $branch" }
if (-not $Apply) { Write-Host "$($merged.Count) merged branch(es); run with -Apply to delete them"; exit 0 }

# Each deletion is pinned to the tip that was reported, so a branch pushed to since is refused rather than lost, and its
# old tip is kept locally as refs/slice-clean-remote/<branch> first.
if ((git -C $repo ls-remote $Remote "refs/heads/$main").Split("`t")[0] -ne $mainTip) { Fail "$Remote/$main changed during cleanup, run again" }
$pushArgs = @()
foreach ($branch in $merged) {
    $tip = git -C $repo rev-parse "refs/remotes/$Remote/$branch"
    git -C $repo update-ref "refs/slice-clean-remote/$branch" $tip
    if ($LASTEXITCODE -ne 0) { Fail "could not keep a recovery ref for $branch (an existing refs/slice-clean-remote/ ref may conflict), nothing was deleted" }
    $pushArgs += "--force-with-lease=refs/heads/${branch}:$tip"
}
git -C $repo push $Remote --delete @pushArgs @merged
if ($LASTEXITCODE -ne 0) { Fail "could not delete the branches on $Remote (a branch may have changed since the report, nothing was lost)" }
Write-Host "deleted $($merged.Count) branch(es) on $Remote"
Write-Host "restore one with: git push $Remote refs/slice-clean-remote/<branch>:refs/heads/<branch>"
