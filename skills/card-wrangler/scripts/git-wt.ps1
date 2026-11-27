<#
.SYNOPSIS
    Make, list or remove git worktrees with plain git. Returns PowerShell objects.
.DESCRIPTION
    Create  makes a branch and a worktree for it, then runs .orclite/hooks/post-worktree-create.ps1 if it
            exists. If the hook fails the worktree is left in place and this script fails.
    List    returns every worktree of the repo, the main checkout first.
    Remove  removes a worktree. Refuses one with uncommitted changes. The branch is kept unless -DeleteBranch is
            given, and then it is deleted only if it is merged.
    This script does not take git-wt's command line. git-wt-ps1-compat.ps1 wraps it to do that, and to print JSON.
.PARAMETER Repo
    Any folder in the repo to work in. The same as `git -C <folder>`. Default: the current folder.
.PARAMETER Branch
    Create: the new branch's name.
.PARAMETER Base
    Create: what the new branch starts from (a branch, tag or commit). Default: the current commit.
.PARAMETER Path
    Create: where the worktree goes. Remove: which worktree to remove.
.EXAMPLE
    git-wt.ps1 Create -Branch card-001 -Path ../repo-card-001 -Base main
    git-wt.ps1 List
    git-wt.ps1 Remove -Path ../repo-card-001
#>
#requires -Version 7.3
param(
    [Parameter(Mandatory, Position = 0)][ValidateSet('Create', 'List', 'Remove')]
    [string]$Action,

    [string]$Repo = '.',
    [string]$Branch,
    [string]$Base = 'HEAD',
    [string]$Path,
    [switch]$DeleteBranch
)

$ErrorActionPreference = 'Stop'
$repoDir = [IO.Path]::GetFullPath($Repo)
. (Join-Path $PSScriptRoot 'repo-root.ps1')

function Invoke-Git([string[]]$GitArgs) {
    $output = & git -C $repoDir @GitArgs
    if ($LASTEXITCODE -ne 0) { throw "git $($GitArgs -join ' ') failed (exit $LASTEXITCODE)" }
    $output
}

function Test-SamePath([string]$A, [string]$B) {
    $trim = '/', [IO.Path]::DirectorySeparatorChar
    [IO.Path]::GetFullPath($A).TrimEnd($trim) -ieq [IO.Path]::GetFullPath($B).TrimEnd($trim)
}

# Every worktree as Path, Head, Branch (null if detached) and IsMain.
function Get-WorktreeList {
    $found = @()
    foreach ($line in (Invoke-Git @('worktree', 'list', '--porcelain'))) {
        if ($line -match '^worktree (.+)$') { $found += [pscustomobject]@{ Path = $Matches[1]; Head = $null; Branch = $null; IsMain = ($found.Count -eq 0) } }
        elseif ($line -match '^HEAD (\S+)$') { $found[-1].Head = $Matches[1] }
        elseif ($line -match '^branch refs/heads/(.+)$') { $found[-1].Branch = $Matches[1] }
    }
    $found
}

function Add-Worktree {
    if (-not $Branch -or -not $Path) { throw 'Create needs -Branch and -Path' }
    $worktreePath = [IO.Path]::GetFullPath($Path, $repoDir)
    Invoke-Git @('worktree', 'add', '-q', '-b', $Branch, $worktreePath, $Base) | Out-Null
    $hook = Join-Path (Invoke-Git @('rev-parse', '--show-toplevel')) '.orclite/hooks/post-worktree-create.ps1'
    if (Test-Path $hook) {
        # The hook runs in the new worktree and takes no arguments. Its output goes to stderr, so it never mixes with
        # what this script returns.
        Push-Location $worktreePath
        try { & pwsh -NoProfile -File $hook *>&1 | ForEach-Object { [Console]::Error.WriteLine([string]$_) } }
        finally { Pop-Location }
        if ($LASTEXITCODE -ne 0) { throw "post-worktree-create.ps1 failed (exit $LASTEXITCODE)" }
    }
    [pscustomobject]@{ Branch = $Branch; Path = $worktreePath }
}

function Remove-Worktree {
    if (-not $Path) { throw 'Remove needs -Path' }
    $fullPath = [IO.Path]::GetFullPath($Path, $repoDir)
    $worktree = Get-WorktreeList | Where-Object { Test-SamePath $_.Path $fullPath } | Select-Object -First 1
    if (-not $worktree) { throw "$fullPath is not a worktree of this repo" }
    Invoke-Git @('worktree', 'remove', $worktree.Path) | Out-Null
    if ($DeleteBranch -and $worktree.Branch) { Invoke-Git @('branch', '-d', $worktree.Branch) | Out-Null }
    [pscustomobject]@{ Path = $worktree.Path }
}

switch ($Action) {
    'Create' { Add-Worktree }
    'List'   { Get-WorktreeList }
    'Remove' { Remove-Worktree }
}
