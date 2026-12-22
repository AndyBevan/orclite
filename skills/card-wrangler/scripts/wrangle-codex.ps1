<#
.SYNOPSIS
    Launch and manage one background Codex worker per Backlog.md task (card). Run through wrangle.ps1.

.DESCRIPTION
    Same idea as wrangle-claude.ps1, but Codex has no background-session manager here, so this script makes the
    worktree itself and tracks the worker process. The prompt comes from
    ../kickoff and the settings from .orclite/config.json. The orchestrator repo is the one that contains this script. With enableMultiRepo, a card can name another repo for its worker to build in (see Multiple repos in docs/configuration.md). Codex ignores any
    'model-<name>' label on the task.

    The worktree is card-040-codex in worktree.baseDir (or <repos.root>/workspaces/<repo>/ for a card in another repo), on
    branch card-040-codex, so it never clashes with a
    Claude worker on the same card. Worker state (prompt, events, errors, pid) is in <git dir>/wrangle-workers/<card>,
    which git never tracks.

      start   Fill KICKOFF.md from the task and launch a worker. Run it from a Codex session (it reads
              CODEX_THREAD_ID): the worker reports back to that session with `codex queue`.
      attach  Resume the worker's session. Interactive: for the user, not the orchestrator.
      logs    Print the worker's recent output.
      stop    Stop the worker.
      resume  Restart a worker that stopped part-way (codex exec resume on its session).
      clean   Remove every finished worker (-DryRun first): card Done and merged, no uncommitted changes, not running.
      done    Remove the worktree, branch, Codex session and worker state. Refuses if the worker is still
              running, the worktree has uncommitted changes, the branch is not merged into origin/<main>, or the card is not
              marked Done there.

.EXAMPLE
    wrangle-codex.ps1 start CARD-40
    wrangle-codex.ps1 logs  card-040
#>
#requires -Version 7.3
param(
    [Parameter(Mandatory)][ValidateSet('start', 'attach', 'logs', 'stop', 'done', 'resume', 'clean')]
    [string]$Verb,

    # CARD-40, card-040 or 40 (not needed for clean).
    [string]$Task,

    # What to tell the worker when it resumes (resume only).
    [string]$Message = 'continue',

    # Print what would run and change nothing.
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'wrangle-common.ps1')

# --- helpers ---------------------------------------------------------------

# Worker state (prompt, events, errors, pid) is in <git dir>/wrangle-workers/<card>, which git never tracks.
function Get-WorkerState($Card) {
    $gitDir = [IO.Path]::GetFullPath((git -C $repo rev-parse --git-common-dir), $repo)
    $dir = Join-Path $gitDir "wrangle-workers/$($Card.WorktreeName)"
    [pscustomobject]@{
        Dir    = $dir
        Prompt = Join-Path $dir 'prompt.txt'
        Events = Join-Path $dir 'events.jsonl'
        Errors = Join-Path $dir 'errors.log'
        Pid    = Join-Path $dir 'pid.txt'
    }
}

function Get-ThreadId([string]$Events) {
    if (-not (Test-Path $Events)) { return }
    foreach ($line in (Get-Content $Events)) {
        try { $record = $line | ConvertFrom-Json } catch { continue }
        if ($record -is [pscustomobject] -and $record.PSObject.Properties['type'] -and $record.type -eq 'thread.started') { return $record.thread_id }
    }
}

# The pid file holds the process id and its start time, so a reused pid is not mistaken for the worker.
function Get-WorkerProcess([string]$PidFile) {
    if (-not (Test-Path $PidFile)) { return }
    $saved = Get-Content $PidFile
    $process = Get-Process -Id ([int]$saved[0]) -ErrorAction SilentlyContinue
    if ($process -and $process.StartTime.ToFileTimeUtc() -eq [long]$saved[1]) { $process }
}

# --- what the worker is told (the two parts of KICKOFF.md that differ from Claude) ------------------------

# Fills <code-review> in KICKOFF.md. A shell command, so the review runs as its own Codex process rather than
# inside the worker's session.
function Get-CodeReviewInstruction {
    "``codex review --base $(Get-MainBranch)``"
}

# Fills <report-to> in KICKOFF.md.
function Get-ReportInstruction([string]$OrchestratorName) {
    "run ``codex queue --thread $OrchestratorName --message <text>`` to send a message"
}

# --- hooks: what wrangle-common calls; each agent script supplies its own -------------------

function Get-WorkerBranch($Card) { "$($Card.WorktreeName)-codex" }

function Get-WorkerWorktree($Card) { Get-WorktreePath (Get-WorkerBranch $Card) }

# Does a session or worker state already exist for the card? (start, done and clean use it)
function Test-WorkerExists($Card) { Test-Path (Get-WorkerState $Card).Dir }

# Returns the 'still running' text if the card's worker is running now, otherwise nothing.
function Test-WorkerRunning($Card) {
    if (Get-WorkerProcess (Get-WorkerState $Card).Pid) { 'still running' }
}

# Who the worker reports to; fails if there is none.
function Get-OrchestratorName {
    if (-not $env:CODEX_THREAD_ID) { Fail 'not running inside a Codex session: CODEX_THREAD_ID is not set' }
    $env:CODEX_THREAD_ID
}

# Runs `codex <CodexArgs>` in a hidden pwsh with stdin, stdout and stderr redirected to files. PowerShell, not this
# script, finds codex, so the worker runs whatever typing `codex` would: .exe, .cmd, .ps1 or anything else on PATH.
function Start-Codex([string]$CodexArgs, [string]$Directory, [string]$In, [string]$Out, [string]$Err) {
    $command = "-NoProfile -Command `"& codex $CodexArgs; exit `$LASTEXITCODE`""
    Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList $command -WorkingDirectory $Directory -PassThru -WindowStyle Hidden -RedirectStandardInput $In -RedirectStandardOutput $Out -RedirectStandardError $Err
}

# Starts Codex in the worktree, with its prompt, events and errors in the worker state folder.
function Start-Agent([string]$Worktree, [string]$Prompt) {
    $state = Get-WorkerState (Get-CurrentCard)
    New-Item -ItemType Directory -Path $state.Dir -Force | Out-Null
    Set-Content $state.Prompt $Prompt
    # No -C: Codex starts in the worktree, and a path in the command line would have to survive PowerShell and cmd quoting.
    $process = Start-Codex "exec --json --dangerously-bypass-approvals-and-sandbox -" $Worktree $state.Prompt $state.Events $state.Errors
    Set-Content $state.Pid @($process.Id, $process.StartTime.ToFileTimeUtc())
    "worker PID $($process.Id); logs: $($state.Events)"
}

# `codex exec resume` on the worker's session, in its worktree, with $Message as the next prompt. The session id comes
# from the first run's events.jsonl; each resume logs to its own events-<time>.jsonl.
function Resume-Agent($Card, [string]$Worktree) {
    $state = Get-WorkerState $Card
    $threadId = Get-ThreadId $state.Events
    if (-not $threadId) { Fail "session id not found in $($state.Events)" }
    $resumePrompt = Join-Path $state.Dir 'resume-prompt.txt'
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $resumeEvents = Join-Path $state.Dir "events-$stamp.jsonl"
    $resumeErrors = Join-Path $state.Dir "errors-$stamp.log"
    Set-Content $resumePrompt $Message
    $process = Start-Codex "exec resume --json --dangerously-bypass-approvals-and-sandbox $threadId -" $Worktree $resumePrompt $resumeEvents $resumeErrors
    Set-Content $state.Pid @($process.Id, $process.StartTime.ToFileTimeUtc())
    "worker PID $($process.Id); logs: $resumeEvents"
}

# Stops the running agent. Only the stop verb uses it: done, clean and resume refuse a running worker instead.
function Stop-Agent($Card) {
    $process = Get-WorkerProcess (Get-WorkerState $Card).Pid
    if (-not $process) { Fail "worker '$($Card.Name)' is not running" }
    Write-Host "stop worker PID $($process.Id)"
    if ($DryRun) { return }
    taskkill /PID $process.Id /T /F | Out-Host
    if ($LASTEXITCODE -ne 0) { Fail "could not stop worker PID $($process.Id)" }
}

function Show-AgentLogs($Card) {
    $state = Get-WorkerState $Card
    if (-not (Test-Path $state.Dir)) { Fail "no worker named '$($Card.Name)'" }
    $latest = Get-ChildItem $state.Dir -Filter 'events*.jsonl' | Sort-Object LastWriteTime | Select-Object -Last 1
    if ($latest) { Get-Content $latest.FullName -Tail 40 }
    $latestErrors = Get-ChildItem $state.Dir -Filter 'errors*.log' | Sort-Object LastWriteTime | Select-Object -Last 1
    if ($latestErrors) { Get-Content $latestErrors.FullName -Tail 20 }
}

function Open-AgentSession($Card) {
    $state = Get-WorkerState $Card
    if (-not (Test-Path $state.Dir)) { Fail "no worker named '$($Card.Name)'" }
    $threadId = Get-ThreadId $state.Events
    if (-not $threadId) { Fail "session id not yet in $($state.Events)" }
    Write-Host "codex resume --include-non-interactive $threadId"
    if (-not $DryRun) { codex resume --include-non-interactive $threadId }
}

# Deletes the Codex session and the worker state folder. False if the session could not be deleted.
# Nothing to stop: a Codex worker that is not running holds nothing open (a running one is refused before this).
function Stop-IdleSessions($Card) { $true }

function Remove-AgentSession($Card) {
    $state = Get-WorkerState $Card
    $threadId = Get-ThreadId $state.Events
    if ($threadId) {
        codex delete --force $threadId | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Host "  could not delete Codex session $threadId" -ForegroundColor Yellow; return $false }
    }
    Remove-Item -LiteralPath $state.Dir -Recurse -Force -ErrorAction SilentlyContinue
    $true
}

# --- main ------------------------------------------------------------------

# Only checks that there is a Codex to run; which one is left to PowerShell (see Start-Codex).
if (-not (Get-Command codex -CommandType Application, ExternalScript -ErrorAction SilentlyContinue)) { Fail 'Codex CLI (codex) not on PATH' }
Invoke-Verb
