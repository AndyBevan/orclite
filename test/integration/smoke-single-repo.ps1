<#
.SYNOPSIS
    Real-Claude smoke test, one repo: start a worker on a trivial card, read its logs, merge, done.

.DESCRIPTION
    Not part of the Pester suite (it is not named *.Tests.ps1): it uses real tokens. Run it on purpose, for example before a
    release or after changing wrangle-claude.ps1.

    Builds a scratch repo under -Root with orclite installed and one card, then runs wrangle.ps1 start (a real `claude --bg`
    worker), waits for the worker to commit smoke.txt, reads its logs, merges the branch and runs done.

    Claude runs with its config in a folder inside the scratch run, so your own Claude config is never changed. Your login is
    copied into it from your own config (.credentials.json). The scratch run is deleted at the end unless -Keep is given;
    -Keep also leaves it behind when a check fails. The shared parts are in smoke-common.ps1.

.EXAMPLE
    pwsh test/integration/smoke-single-repo.ps1 -Root C:\scratch
    pwsh test/integration/smoke-single-repo.ps1 -Root C:\scratch -Keep
#>
#requires -Version 7.3
param(
    # A folder for the scratch run (a new folder is made inside it).
    [Parameter(Mandatory)][string]$Root,
    # Leave the scratch run behind, to look at.
    [switch]$Keep,
    # How long to wait for the worker to commit, and again to finish.
    [int]$TimeoutSeconds = 300,
    # Check the prerequisites and print what would run; change nothing.
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'smoke-common.ps1')

Invoke-Smoke 'smoke-single-repo' 'a real worker builds smoke.txt in a worktree of one repo; then merge and done' $Root -Keep:$Keep -DryRun:$DryRun {
    param($run, $configDir)
    $repo = Join-Path $run 'repo'
    $worktree = Join-Path $run 'repo.worktrees/card-001'

    New-SmokeGitRepo $repo
    Install-Orclite $repo
    New-SmokeCard $repo
    git -C $repo add -A; git -C $repo commit -q -m orclite
    Initialize-SmokeClaudeConfig $configDir @($repo, $worktree)

    $r = Invoke-Wrangle $repo 'start', 'CARD-001'
    Check 'start launches a real worker' ($r.Code -eq 0 -and $r.Text -match 'backgrounded') $r.Text

    Check 'the worker committed on its branch' (Wait-WorkerCommit $worktree $TimeoutSeconds)
    Check 'smoke.txt says ok' ((Test-Path (Join-Path $worktree 'smoke.txt')) -and ((Get-Content (Join-Path $worktree 'smoke.txt') -Raw).Trim() -eq 'ok'))
    Check 'logs reads the session' ((Invoke-Wrangle $repo 'logs', 'CARD-001').Code -eq 0)
    Check 'the worker finished' (Wait-WorkerIdle 'card-001' $TimeoutSeconds)

    git -C $repo merge -q --no-ff worktree-card-001 -m 'merge card-001' 2>&1 | Out-Null
    $r = Invoke-Wrangle $repo 'done', 'CARD-001'
    Check 'done succeeds' ($r.Code -eq 0) $r.Text
    Check 'the worktree folder is gone' (-not (Test-Path $worktree))
    Check 'the branch is gone' (-not (git -C $repo branch --list worktree-card-001))
}
