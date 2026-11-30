<#
.SYNOPSIS
    Launch and manage one background worker per Backlog.md task (card), on Claude or Codex.

.DESCRIPTION
    Reads 'agent' ('claude' or 'codex'; default 'claude') from .orclite/config.json and runs
    wrangle-claude.ps1 or wrangle-codex.ps1 with the same arguments. The task is given by id: CARD-40, card-040 or 40.
    See those scripts for what each verb does.

.EXAMPLE
    wrangle.ps1 start CARD-40
    wrangle.ps1 logs  card-040
#>
#requires -Version 7.3
param(
    [Parameter(Mandatory)][ValidateSet('start', 'attach', 'logs', 'stop', 'done', 'resume', 'clean')]
    [string]$Verb,

    # CARD-40, card-040 or 40 (not needed for clean).
    [string]$Task,

    # What to tell the worker when it resumes (the message that continues the worker).
    [string]$Message = 'continue',

    # The session name to report to, when not run from inside a Claude session.
    [string]$Orchestrator,

    # Print what would run and change nothing.
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -eq 'Core' -and -not $IsWindows) { throw 'On macOS and Linux use wrangle.sh.' }
. (Join-Path $PSScriptRoot 'repo-root.ps1')
try { $configPath = Join-Path (Get-RepoRoot) '.orclite/config.json' }
catch { Write-Host "FAIL: $($_.Exception.Message)" -ForegroundColor Red; exit 1 }
$repoRoot = Get-RepoRoot
# Only the verbs that read or change a card need Backlog.md; stop, logs, attach and clean must work without it.
$needsBacklog = $Verb -in 'start', 'resume', 'done'
if (-not (Test-Path $configPath) -or ($needsBacklog -and -not (Test-Path (Join-Path $repoRoot 'backlog/config.yml')))) {
    $setup = Join-Path $PSScriptRoot 'setup-repo.ps1'
    Write-Host "FAIL: this repo is not set up (.orclite/ or backlog/ is missing). Run once: pwsh $setup -Target $repoRoot" -ForegroundColor Red; exit 1
}
$config = Get-Content $configPath -Raw | ConvertFrom-Json
$agent = if ($config.PSObject.Properties['agent']) { $config.agent } else { 'claude' }
if ($agent -notin 'claude', 'codex') { Write-Host "FAIL: config.json 'agent' must be 'claude' or 'codex', got '$agent'" -ForegroundColor Red; exit 1 }

& (Join-Path $PSScriptRoot "wrangle-$agent.ps1") @PSBoundParameters
exit $LASTEXITCODE
