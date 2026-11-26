<#
.SYNOPSIS
    Runs orclite end to end with the real `claude --bg`: start a worker on a trivial card, read its logs, merge, done.

.DESCRIPTION
    Not part of the Pester suite (it is not named *.Tests.ps1): it uses real tokens and needs real credentials. Run it on
    purpose, for example before a release or after changing wrangle-claude.ps1.

    It builds a scratch repo under -Root, installs orclite, and runs Claude with CLAUDE_CONFIG_DIR pointing at a config
    folder inside the scratch run, so your own Claude config is never read or changed. That config holds the two flags a
    person would otherwise accept by hand: the workspace trust prompt for the repo and its worktree, and the
    bypass-permissions disclaimer. The only thing taken from you is CLAUDE_CODE_OAUTH_TOKEN (the process or user
    environment variable), passed to the child processes and never printed.

    The scratch run is deleted at the end unless -Keep is given. -Keep also leaves it behind when a step fails.

.EXAMPLE
    pwsh test/integration/worker-lifecycle-with-real-claude.ps1 -Root C:\scratch
    pwsh test/integration/worker-lifecycle-with-real-claude.ps1 -Root C:\scratch -Keep
    pwsh test/integration/worker-lifecycle-with-real-claude.ps1 -Root C:\scratch -DryRun
#>
#requires -Version 7.3
param(
    # A folder for the scratch run (a new smoke-<time> folder is made inside it).
    [Parameter(Mandatory)][string]$Root,

    # Leave the scratch run behind, to look at.
    [switch]$Keep,

    # How long to wait for the worker to commit.
    [int]$TimeoutSeconds = 300,

    # Print what would run and change nothing.
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$orclite = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$run = Join-Path (Resolve-Path $Root).Path "smoke-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
$repo = Join-Path $run 'repo'
$configDir = Join-Path $run 'claude-config'
$worktree = Join-Path $run 'repo.worktrees/card-001'
$wrangle = '.claude/skills/card-wrangler/scripts/wrangle.ps1'

$token = if ($env:CLAUDE_CODE_OAUTH_TOKEN) { $env:CLAUDE_CODE_OAUTH_TOKEN } else { [Environment]::GetEnvironmentVariable('CLAUDE_CODE_OAUTH_TOKEN', 'User') }
if (-not $token) { throw 'CLAUDE_CODE_OAUTH_TOKEN is not set (process or user environment): the worker needs it to log in.' }
if (-not (Get-Command claude -ErrorAction SilentlyContinue)) { throw 'claude is not on PATH' }
if (-not (Get-Command backlog -ErrorAction SilentlyContinue)) { throw 'backlog is not on PATH' }

$steps = @(
    "make $repo with orclite installed and one trivial card"
    "write the trust and disclaimer flags into $configDir (not your own Claude config)"
    'wrangle.ps1 start: a real claude --bg worker'
    "wait up to $TimeoutSeconds s for the worker to commit smoke.txt on its branch"
    'wrangle.ps1 logs'
    'merge the branch into main, then wrangle.ps1 done (stops the idle session, removes worktree, branch and session)'
    'stop the daemon that used the scratch config'
    $(if ($Keep) { "leave $run" } else { "delete $run" })
)
if ($DryRun) { $steps | ForEach-Object { Write-Host "would: $_" }; return }

$failures = [System.Collections.Generic.List[string]]::new()
function Check([string]$Name, [bool]$Ok, [string]$Detail = '') {
    if ($Ok) { Write-Host "  pass  $Name" -ForegroundColor Green }
    else { Write-Host "  FAIL  $Name $Detail" -ForegroundColor Red; $failures.Add($Name) }
}
function Invoke-Wrangle([string[]]$WrangleArgs) {
    $out = pwsh -NoProfile -File (Join-Path $repo $wrangle) @WrangleArgs -Orchestrator smoke 2>&1 | Out-String
    [pscustomobject]@{ Code = $LASTEXITCODE; Text = $out }
}

$savedConfigDir = $env:CLAUDE_CONFIG_DIR
$savedToken = $env:CLAUDE_CODE_OAUTH_TOKEN
try {
    Write-Host "scratch run: $run"
    New-Item -ItemType Directory $repo, $configDir -Force | Out-Null
    Push-Location $repo
    git init -q -b main
    git config user.name smoke; git config user.email smoke@example.invalid; git config commit.gpgsign false
    git commit -q --allow-empty -m init
    Copy-Item (Join-Path $orclite 'skills') (Join-Path $repo '.claude/skills') -Recurse   # what `npx skills add --copy` leaves
    pwsh -NoProfile -File (Join-Path $repo '.claude/skills/card-wrangler/scripts/setup-repo.ps1') -Target $repo | Out-Null
    pwsh -NoProfile -File .claude/skills/card-new/card-new.ps1 -Title 'Smoke test' -Description 'Intent: prove the worker launches. Create a file smoke.txt containing the word ok and commit it on your branch.' -Ac 'smoke.txt exists with ok' | Out-Null
    git add -A; git commit -q -m orclite 2>$null
    Check 'orclite installed and card created' ($LASTEXITCODE -eq 0)

    # The two things a person accepts by hand: workspace trust (keyed by path, both slash styles) and the disclaimer.
    $projects = [ordered]@{}
    foreach ($path in @($repo, $worktree)) {
        foreach ($key in @($path, $path.Replace('\', '/'))) {
            $projects[$key] = [ordered]@{ hasTrustDialogAccepted = $true; hasCompletedProjectOnboarding = $true; allowedTools = @() }
        }
    }
    [ordered]@{ hasCompletedOnboarding = $true; projects = $projects } | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $configDir '.claude.json')
    '{ "skipDangerousModePermissionPrompt": true }' | Set-Content (Join-Path $configDir 'settings.json')

    $env:CLAUDE_CONFIG_DIR = $configDir
    $env:CLAUDE_CODE_OAUTH_TOKEN = $token

    $r = Invoke-Wrangle 'start', 'CARD-001'
    Check 'start launches a real worker' ($r.Code -eq 0 -and $r.Text -match 'backgrounded') $r.Text

    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    $committed = $false
    while ([DateTime]::UtcNow -lt $deadline -and -not $committed) {
        Start-Sleep -Seconds 5
        $committed = (Test-Path $worktree) -and [bool](git -C $worktree log --oneline main..HEAD 2>$null)
    }
    Check 'the worker committed on its branch' $committed
    Check 'smoke.txt says ok' ((Test-Path (Join-Path $worktree 'smoke.txt')) -and ((Get-Content (Join-Path $worktree 'smoke.txt') -Raw).Trim() -eq 'ok'))

    $r = Invoke-Wrangle 'logs', 'CARD-001'
    Check 'logs reads the session' ($r.Code -eq 0)

    # The worker commits before it has finished (it still sets the card Done), so wait for its session to go idle.
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        Start-Sleep -Seconds 5
        $sessions = @(claude agents --json --all | ConvertFrom-Json | Where-Object { $_.PSObject.Properties['name'] -and $_.name -eq 'card-001' })
        $busy = [bool]($sessions | Where-Object { $_.PSObject.Properties['state'] -and $_.state -in 'working', 'running' })
    } while ($busy -and [DateTime]::UtcNow -lt $deadline)
    Check 'the worker finished' (-not $busy)

    git merge -q --no-ff worktree-card-001 -m 'merge card-001' 2>&1 | Out-Null
    $r = Invoke-Wrangle 'done', 'CARD-001'
    Check 'done succeeds' ($r.Code -eq 0) $r.Text
    Check 'the worktree folder is gone' (-not (Test-Path $worktree))
    Check 'the branch is gone' (-not (git branch --list worktree-card-001))
    Pop-Location
}
catch { Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red; $failures.Add($_.Exception.Message) }
finally {
    if ((Get-Location).Path -like "$run*") { Set-Location $PSScriptRoot }
    $env:CLAUDE_CONFIG_DIR = $savedConfigDir
    $env:CLAUDE_CODE_OAUTH_TOKEN = $savedToken
    if (-not $savedConfigDir) { Remove-Item Env:CLAUDE_CONFIG_DIR -ErrorAction SilentlyContinue }
    if (-not $savedToken) { Remove-Item Env:CLAUDE_CODE_OAUTH_TOKEN -ErrorAction SilentlyContinue }
}

# Stop the daemon that served the scratch config (its own, because CLAUDE_CONFIG_DIR was set), then clean up.
$env:CLAUDE_CONFIG_DIR = $configDir
# A failed run can leave the worker's session open, and it would keep its folder from being deleted.
foreach ($session in @(claude agents --json --all 2>$null | ConvertFrom-Json)) { claude stop $session.sessionId.Substring(0, 8) 2>&1 | Out-Null }
claude daemon stop 2>&1 | Out-Null
if ($savedConfigDir) { $env:CLAUDE_CONFIG_DIR = $savedConfigDir } else { Remove-Item Env:CLAUDE_CONFIG_DIR -ErrorAction SilentlyContinue }

if ($Keep -or $failures.Count) {
    Write-Host "left in place: $run"
}
else {
    Remove-Item $run -Recurse -Force
    Write-Host "deleted $run"
}
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host 'smoke test passed' -ForegroundColor Green
