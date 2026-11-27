<#
.SYNOPSIS
    Real-Claude smoke test, two repos: a card in the orchestrator repo is built by a worker in another repo.

.DESCRIPTION
    Not part of the Pester suite (it is not named *.Tests.ps1): it uses real tokens. Run it on purpose, for example before a
    release or after changing multi-repo support.

    Builds a scratch orchestrator repo (orclite installed, enableMultiRepo on, one card labelled repo:product-a) and a
    product-a repo that has had setup-repo run. Runs wrangle.ps1 start, waits for the worker to commit smoke.txt in product-a,
    checks it set the card Done in the orchestrator, merges the branch in product-a and runs done.

    Claude runs with its config in a folder inside the scratch run, so your own Claude config is never changed. Your login is
    copied into it from your own config (.credentials.json). The scratch run is deleted at the end unless -Keep is given;
    -Keep also leaves it behind when a check fails. The shared parts are in smoke-common.ps1.

.EXAMPLE
    pwsh test/integration/smoke-multi-repo.ps1 -Root C:\scratch
    pwsh test/integration/smoke-multi-repo.ps1 -Root C:\scratch -Keep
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

Invoke-Smoke 'smoke-multi-repo' 'a card labelled repo:product-a in the orchestrator is built in product-a; then merge and done' $Root -Keep:$Keep -DryRun:$DryRun {
    param($run, $configDir)
    $orch = Join-Path $run 'orchestrator'
    $home_ = Join-Path $run 'orclite-home'
    $product = Join-Path $home_ 'repos/product-a'
    $worktree = Join-Path $home_ 'workspaces/product-a/card-001'

    New-SmokeGitRepo $orch
    Install-Orclite $orch
    Set-SmokeConfig $orch 'enableMultiRepo' $true
    Set-SmokeConfig $orch 'repos' ([pscustomobject]@{ root = $home_ })
    Set-Content (Join-Path $orch '.orclite/repos.json') '{ "repos": { "product-a": {} } }'
    New-SmokeCard $orch -Repo 'product-a'
    git -C $orch add -A; git -C $orch commit -q -m orclite

    New-SmokeGitRepo $product
    Install-Orclite $product -SkillsFrom $orch
    git -C $product add -A; git -C $product commit -q -m orclite
    Initialize-SmokeClaudeConfig $configDir @($orch, $product, $worktree)

    $r = Invoke-Wrangle $orch 'start', 'CARD-001'
    Check 'start launches a real worker in product-a' ($r.Code -eq 0 -and $r.Text -match 'backgrounded') $r.Text

    Check 'the worker committed on its branch in product-a' (Wait-WorkerCommit $worktree $TimeoutSeconds)
    Check 'smoke.txt says ok' ((Test-Path (Join-Path $worktree 'smoke.txt')) -and ((Get-Content (Join-Path $worktree 'smoke.txt') -Raw).Trim() -eq 'ok'))
    Check 'the worker finished' (Wait-WorkerIdle 'card-001' $TimeoutSeconds)
    $card = Get-ChildItem (Join-Path $orch 'backlog/tasks') -Filter 'card-001*' | Select-Object -First 1
    Check 'the card is Done in the orchestrator' ((Get-Content $card.FullName -Raw) -match '(?m)^status:\s*Done\s*$')
    Check 'the worker left no card changes in product-a' (-not (Get-ChildItem (Join-Path $worktree 'backlog/tasks') -Filter 'card-001*' -ErrorAction SilentlyContinue))

    git -C $product merge -q --no-ff worktree-card-001 -m 'merge card-001' 2>&1 | Out-Null
    $r = Invoke-Wrangle $orch 'done', 'CARD-001'
    Check 'done succeeds' ($r.Code -eq 0) $r.Text
    Check 'the worktree folder is gone' (-not (Test-Path $worktree))
    Check 'the branch is gone from product-a' (-not (git -C $product branch --list worktree-card-001))
}
