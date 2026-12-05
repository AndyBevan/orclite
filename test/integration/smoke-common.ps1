# Shared parts of the real-Claude smoke scripts (smoke-*.ps1). Dot-source it; it is not run on its own.
#
# Each smoke script is one scenario: it builds scratch repos, starts a real `claude --bg` worker with wrangle.ps1, and checks
# the result. This file holds what they all need: the scratch run, an isolated Claude config with your login copied in,
# waiting for the worker, and cleanup. Not part of the Pester suite: these use real tokens.

Set-StrictMode -Version Latest

$script:Orclite = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$script:SmokeFailures = [System.Collections.Generic.List[string]]::new()

function Check([string]$Name, [bool]$Ok, [string]$Detail = '') {
    if ($Ok) { Write-Host "  pass  $Name" -ForegroundColor Green }
    else { Write-Host "  FAIL  $Name $Detail" -ForegroundColor Red; $script:SmokeFailures.Add($Name) }
}

# A new git repo with a commit and a test identity.
function New-SmokeGitRepo([string]$Path) {
    New-Item -ItemType Directory $Path -Force | Out-Null
    git -C $Path init -q -b main
    git -C $Path config user.name smoke
    git -C $Path config user.email smoke@example.invalid
    git -C $Path config commit.gpgsign false
    git -C $Path config core.autocrlf false
    git -C $Path commit -q --allow-empty -m init
}

# Installs orclite into $Path the way `npx skills add --copy` leaves it, then runs setup-repo there. $Path may be another
# repo than the one the skills were copied into (setup-repo -Target), as for a repo the cards build in.
function Install-Orclite([string]$Path, [string]$SkillsFrom = $Path) {
    if (-not (Test-Path (Join-Path $SkillsFrom '.claude/skills'))) { Copy-Item (Join-Path $script:Orclite 'skills') (Join-Path $SkillsFrom '.claude/skills') -Recurse }
    pwsh -NoProfile -File (Join-Path $SkillsFrom '.claude/skills/card-wrangler/scripts/setup-repo.ps1') -Target $Path | Out-Null
}

# Creates the one card the scenarios build: the worker makes smoke.txt containing 'ok' and commits it. $Label is optional.
function New-SmokeCard([string]$OrchRepo, [string]$Repo = '') {
    $cardArgs = @('-Title', 'Smoke test', '-Description', 'Intent: prove the worker launches. Create a file smoke.txt containing the word ok and commit it on your branch.', '-Ac', 'smoke.txt exists with ok')
    if ($Repo) { $cardArgs += '-Repo', $Repo }
    pwsh -NoProfile -File (Join-Path $OrchRepo '.claude/skills/card-new/card-new.ps1') @cardArgs | Out-Null
}

# Sets one key in a repo's .orclite/config.json.
function Set-SmokeConfig([string]$Repo, [string]$Key, $Value) {
    $path = Join-Path $Repo '.orclite/config.json'
    $cfg = Get-Content $path -Raw | ConvertFrom-Json
    $cfg | Add-Member -NotePropertyName $Key -NotePropertyValue $Value -Force
    $cfg | ConvertTo-Json -Depth 6 | Set-Content $path
}

# Makes the Claude config folder the workers use: your login copied from your own config (the file is deleted with the run),
# plus the two things a person accepts by hand: workspace trust for each path in $TrustedPaths and the bypass-permissions
# disclaimer. Your own Claude config is never changed.
function Initialize-SmokeClaudeConfig([string]$ConfigDir, [string[]]$TrustedPaths) {
    $own = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $HOME '.claude' }
    $login = Join-Path $own '.credentials.json'
    if (-not (Test-Path $login)) { throw "no Claude login found at ${login}: run `claude` and log in first" }
    New-Item -ItemType Directory $ConfigDir -Force | Out-Null
    Copy-Item $login (Join-Path $ConfigDir '.credentials.json')
    $projects = [ordered]@{}
    foreach ($path in $TrustedPaths) {
        foreach ($key in @($path, $path.Replace('\', '/'))) {
            $projects[$key] = [ordered]@{ hasTrustDialogAccepted = $true; hasCompletedProjectOnboarding = $true; allowedTools = @() }
        }
    }
    [ordered]@{ hasCompletedOnboarding = $true; projects = $projects } | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $ConfigDir '.claude.json')
    '{ "skipDangerousModePermissionPrompt": true }' | Set-Content (Join-Path $ConfigDir 'settings.json')
    $env:CLAUDE_CONFIG_DIR = $ConfigDir   # Invoke-Smoke puts the caller's value back
}

# Runs wrangle.ps1 from the orchestrator repo. Returns Code and Text.
function Invoke-Wrangle([string]$OrchRepo, [string[]]$WrangleArgs) {
    $out = pwsh -NoProfile -File (Join-Path $OrchRepo '.claude/skills/card-wrangler/scripts/wrangle.ps1') @WrangleArgs -Orchestrator smoke 2>&1 | Out-String
    [pscustomobject]@{ Code = $LASTEXITCODE; Text = $out }
}

# Waits until the branch in $Worktree has a commit beyond main. Returns whether it did.
function Wait-WorkerCommit([string]$Worktree, [int]$TimeoutSeconds) {
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        Start-Sleep -Seconds 5
        if ((Test-Path $Worktree) -and [bool](git -C $Worktree log --oneline main..HEAD 2>$null)) { return $true }
    } while ([DateTime]::UtcNow -lt $deadline)
    $false
}

# The worker commits before it has finished (it still sets the card Done), so wait for its session to go idle.
# Returns whether it did.
function Wait-WorkerIdle([string]$SessionName, [int]$TimeoutSeconds) {
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        Start-Sleep -Seconds 5
        $sessions = @(claude agents --json --all | ConvertFrom-Json | Where-Object { $_.PSObject.Properties['name'] -and $_.name -eq $SessionName })
        $busy = [bool]($sessions | Where-Object { $_.PSObject.Properties['state'] -and $_.state -in 'working', 'running' })
    } while ($busy -and [DateTime]::UtcNow -lt $deadline)
    -not $busy
}

# Runs one scenario in a new scratch folder. $Scenario is called with the run's folder and its Claude config folder; it builds
# the repos, calls Initialize-SmokeClaudeConfig, and checks. The Claude config is pointed at the scratch one for the
# scenario only. Afterwards the daemon that served it is stopped and the folder deleted (unless -Keep, or a check failed).
function Invoke-Smoke([string]$Name, [string]$Summary, [string]$Root, [switch]$Keep, [switch]$DryRun, [scriptblock]$Scenario) {
    if (-not (Get-Command claude -ErrorAction SilentlyContinue)) { throw 'claude is not on PATH' }
    if (-not (Get-Command backlog -ErrorAction SilentlyContinue)) { throw 'backlog is not on PATH' }
    if ($DryRun) { Write-Host "would run ${Name}: $Summary"; return }

    $run = Join-Path (Resolve-Path $Root).Path "$Name-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    $configDir = Join-Path $run 'claude-config'
    $savedConfigDir = $env:CLAUDE_CONFIG_DIR
    try {
        Write-Host "scratch run: $run"
        New-Item -ItemType Directory $run -Force | Out-Null
        & $Scenario $run $configDir
    }
    catch { Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red; $script:SmokeFailures.Add($_.Exception.Message) }
    finally {
        if ((Get-Location).Path -like "$run*") { Set-Location $PSScriptRoot }
        # Stop the daemon that served the scratch config (its own, because CLAUDE_CONFIG_DIR was set). A failed run can leave
        # the worker's session open, and it would keep its folder from being deleted.
        if (Test-Path $configDir) {
            $env:CLAUDE_CONFIG_DIR = $configDir
            foreach ($session in @(claude agents --json --all 2>$null | ConvertFrom-Json)) { claude stop $session.sessionId.Substring(0, 8) 2>&1 | Out-Null }
            claude daemon stop 2>&1 | Out-Null
        }
        if ($savedConfigDir) { $env:CLAUDE_CONFIG_DIR = $savedConfigDir } else { Remove-Item Env:CLAUDE_CONFIG_DIR -ErrorAction SilentlyContinue }
    }

    if ($Keep -or $script:SmokeFailures.Count) { Write-Host "left in place: $run" }
    else { Remove-Item $run -Recurse -Force; Write-Host "deleted $run" }
    if ($script:SmokeFailures.Count) { Write-Host "$($script:SmokeFailures.Count) check(s) failed" -ForegroundColor Red; exit 1 }
    Write-Host "$Name passed" -ForegroundColor Green
}
