<#
.SYNOPSIS
    Launch and manage one background Claude worker per Backlog.md task (card). Run through wrangle.ps1.

.DESCRIPTION
    The task is given by id: CARD-40, card-040 or 40 (the number is matched ignoring zero padding). The worker,
    its session, its worktree and its branch are all named after the padded id (card-040), which also keeps
    paths under the Windows length limit. The prompt comes from ../kickoff and the settings from
    .orclite/config.json. The orchestrator repo is the one that contains this script. With enableMultiRepo, a card can name another repo for its worker to build in (see Multiple repos in docs/configuration.md).

      start   Fill KICKOFF.md from the task and launch a worker in its own worktree. The model comes from a
              'model-<name>' label on the task, else 'defaultWorkerModel' in config.json, else nothing
              is passed (the user's default).
      attach  Open the worker's session. Interactive: for the user, not the orchestrator.
      logs    Print the worker's recent output.
      stop    Stop the worker.
      resume  Restart a worker that stopped part-way (for example at a usage limit), keeping its conversation.
      clean   Remove every finished worker (-DryRun first): card Done and merged, no uncommitted changes, not working.
      done    Remove the worker's sessions, worktree and branch (claude rm). Refuses if the worktree has
              uncommitted changes, the branch is not merged into origin/<main>, or the card is not marked Done there.

.EXAMPLE
    wrangle-claude.ps1 start CARD-40
    wrangle-claude.ps1 logs  card-040
#>
#requires -Version 7.3
param(
    [Parameter(Mandatory)][ValidateSet('start', 'attach', 'logs', 'stop', 'done', 'resume', 'clean')]
    [string]$Verb,

    # CARD-40, card-040 or 40 (not needed for clean).
    [string]$Task,

    # What to tell the worker when it resumes (resume only).
    [string]$Message = 'continue',

    # Session name the worker reports back to. Defaults to the Claude session
    # this script was launched from. Only needed when run outside a session.
    [string]$Orchestrator,

    # Print what would run and change nothing.
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# --- helpers ---------------------------------------------------------------

. (Join-Path $PSScriptRoot 'wrangle-common.ps1')

# Every session on this machine, read once per run (Read-Sessions refreshes it). Fails the whole run if 'claude agents' fails:
# "no sessions" must never be guessed from an error.
$script:Sessions = $null
function Read-Sessions {
    $out = claude agents --json --all
    if ($LASTEXITCODE -ne 0) { Fail "'claude agents' failed (exit $LASTEXITCODE), so the sessions are unknown" }
    $script:Sessions = @($out | ConvertFrom-Json)
}

function Find-Sessions([string]$Name) {
    if ($null -eq $script:Sessions) { Read-Sessions }
    @($script:Sessions | Where-Object { $_.PSObject.Properties['name'] -and $_.name -eq $Name })
}

# A resume leaves the old session behind with the same name, so take the newest: that is the live conversation.
function Find-Session([string]$Name) {
    Find-Sessions $Name | Sort-Object { if ($_.PSObject.Properties['startedAt']) { $_.startedAt } else { 0 } } | Select-Object -Last 1
}

function Test-Active($Session) {
    $Session.PSObject.Properties['state'] -and $Session.state -in 'working', 'running'
}

# claude rm on every session in the list. False if any failed.
function Remove-Sessions($Sessions) {
    $ok = $true
    foreach ($session in $Sessions) {
        claude rm $session.sessionId.Substring(0, 8) | Out-Null
        if ($LASTEXITCODE -ne 0) { $ok = $false; Write-Host "  could not remove session $($session.sessionId)" -ForegroundColor Yellow }
    }
    $ok
}

# The Claude session this script was launched from: walk up the process tree
# until a process id matches a running session. Returns nothing outside a session.
function Get-CallerSessionName {
    $sessionByPid = @{}
    $out = claude agents --json
    if ($LASTEXITCODE -ne 0) { Fail "'claude agents' failed (exit $LASTEXITCODE), so this session cannot be identified" }
    foreach ($session in ($out | ConvertFrom-Json)) { if (-not $session.PSObject.Properties["pid"]) { continue }; $sessionByPid[[int]$session.pid] = $session }

    $processId = $PID
    while ($processId) {
        if ($sessionByPid.ContainsKey($processId)) { return $sessionByPid[$processId].name }
        $process = Get-CimInstance Win32_Process -Filter "ProcessId=$processId" -ErrorAction SilentlyContinue
        if (-not $process) { break }
        $processId = [int]$process.ParentProcessId
    }
}

# The model the worker runs on. A task can name one with a label, 'model-sonnet'.
# Without one, config.json may set 'defaultWorkerModel'. Without either, no model is passed and the worker
# gets the user's default. Returns $null for "pass nothing". An unrecognised value fails here, so a typo cannot
# launch a worker on the wrong model.
function Get-WorkerModel([string]$TaskFile, $Config) {
    # Block list ('  - model-haiku') or flow list ('labels: [model-haiku]'), in the frontmatter only.
    $model = $null
    foreach ($line in Get-Frontmatter (Get-Content $TaskFile)) {
        if ($line -match '^\s+-\s+["'']?model-([^\s"'']+)' -or $line -match '^labels:\s*\[.*?(?<![\w-])["'']?model-([^\s,\]"'']+)') { $model = $Matches[1].Trim(); break }
    }
    if (-not $model) { $model = Get-ConfigValue $Config 'defaultWorkerModel' }
    if (-not $model) { return $null }
    if ($model -notmatch '^(haiku|sonnet|opus|fable|claude-[a-z0-9.-]+)$') {
        # throw, not Fail: this runs after the worktree exists, and Start-Worker's catch removes the half-made worker.
        throw "model '$model' is not recognised (use haiku, sonnet, opus, fable or a full claude-... model id); set it with a 'model-<name>' label on $TaskFile or in 'defaultWorkerModel' in config.json"
    }
    $model
}

# --- what the worker is told (the two parts of KICKOFF.md that differ from Codex) ------------------------

# Fills <code-review> in KICKOFF.md.
function Get-CodeReviewInstruction {
    '`/code-review medium`.'
}

# Fills <report-to> in KICKOFF.md.
function Get-ReportInstruction([string]$OrchestratorName) {
    "use SendMessage to send a message to the session named $OrchestratorName"
}

# Runs `claude` in $Dir. Workers inherit this process's environment. If the token is set on the host (User scope)
# but not in this session, pass it to the worker for this launch only; if it is set nowhere, add nothing.
function Invoke-Claude([string]$Dir, [string[]]$ClaudeArgs) {
    $tokenName = 'CLAUDE_CODE_OAUTH_TOKEN'
    $tokenBefore = [Environment]::GetEnvironmentVariable($tokenName, 'Process')
    if (-not $tokenBefore) {
        $hostToken = [Environment]::GetEnvironmentVariable($tokenName, 'User')
        if ($hostToken) { [Environment]::SetEnvironmentVariable($tokenName, $hostToken, 'Process') }
    }
    Push-Location $Dir
    try { claude @ClaudeArgs 2>&1 }
    finally {
        Pop-Location
        [Environment]::SetEnvironmentVariable($tokenName, $tokenBefore, 'Process')
    }
}

# --- hooks: what wrangle-common calls; each agent script supplies its own -------------------

function Get-WorkerBranch($Card) { "$(Get-BranchPrefix)$($Card.WorktreeName)" }

function Get-WorkerWorktree($Card) { Get-WorktreePath $Card.WorktreeName }

# Does a session or worker state already exist for the card? (start, done and clean use it)
function Test-WorkerExists($Card) { [bool](Find-Sessions $Card.Name) }

# Returns the 'still working' text if the card's worker is working now, otherwise nothing.
function Test-WorkerRunning($Card) {
    if (Find-Sessions $Card.Name | Where-Object { Test-Active $_ }) { 'still working' }
}

# Who the worker reports to; fails if there is none.
function Get-OrchestratorName {
    $orchestratorName = if ($Orchestrator) { $Orchestrator } else { Get-CallerSessionName }
    if (-not $orchestratorName) { Fail 'not running inside a Claude session: pass -Orchestrator <session name>' }
    $orchestratorName
}

# Starts Claude in the worktree. Returns the "backgrounded" line; throws if no session started.
function Start-Agent([string]$Worktree, [string]$Prompt) {
    $model = Get-WorkerModel $cardFile (Get-Config)
    $claudeArgs = @('--bg', '--name', $name, '--dangerously-skip-permissions')
    if ($model) { $claudeArgs += @('--model', $model) }
    $output = Invoke-Claude $Worktree ($claudeArgs + $Prompt)
    $started = $output | Where-Object { $_ -match 'backgrounded' } | Select-Object -First 1
    if (-not $started) { throw "claude --bg did not start a session:`n$($output -join "`n")" }
    $started.Trim()
}

function Resume-Agent($Card, [string]$Worktree) {
    $session = Find-Session $Card.Name
    $output = Invoke-Claude $Worktree @('--bg', '--resume', $session.sessionId, '--name', $Card.Name, '--dangerously-skip-permissions', $Message)
    $started = $output | Where-Object { $_ -match 'backgrounded' } | Select-Object -First 1
    if (-not $started) { Fail ("claude --bg --resume did not start a session:`n" + ($output -join "`n")) }
    $started.Trim()
}

# attach / logs / stop: find the session by name, then run one claude command on it.
function Invoke-OnSession($Card, [string]$Command) {
    $session = Find-Session $Card.Name
    if (-not $session) { Fail "no session named '$($Card.Name)'" }
    $id = $session.sessionId.Substring(0, 8)
    Write-Host "claude $Command $id ($($Card.Name))"
    if ($DryRun) { return }
    claude $Command $id
    exit $LASTEXITCODE
}

# Stops the running agent. Only the stop verb uses it: done, clean and resume refuse a running worker instead.
function Stop-Agent($Card) { Invoke-OnSession $Card 'stop' }

# Stops the card's finished (idle) sessions so they let go of the worktree folder: on Windows an idle background session
# keeps its folder open and the folder cannot be deleted. False if one will not stop. A working session is refused before this.
function Stop-IdleSessions($Card) {
    $ok = $true
    foreach ($session in Find-Sessions $Card.Name) {
        claude stop $session.sessionId.Substring(0, 8) | Out-Null
        if ($LASTEXITCODE -ne 0) { $ok = $false; Write-Host "  could not stop session $($session.sessionId)" -ForegroundColor Yellow }
    }
    $ok
}

function Show-AgentLogs($Card) { Invoke-OnSession $Card 'logs' }

function Open-AgentSession($Card) { Invoke-OnSession $Card 'attach' }

# claude rm on every session with the card's name (a resume leaves the old one behind). False if any failed.
# A failed start may have left a session behind that the first read did not see, so start reads the list again.
function Remove-AgentSession($Card) {
    if ($Verb -eq 'start') { Read-Sessions }
    Remove-Sessions (Find-Sessions $Card.Name)
}

# --- main ------------------------------------------------------------------

if (-not (Get-Command claude -ErrorAction SilentlyContinue)) { Fail 'claude not on PATH' }
Invoke-Verb
