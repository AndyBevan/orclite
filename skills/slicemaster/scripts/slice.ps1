<#
.SYNOPSIS
    Launch and manage one background worker per Backlog.md task (card), on Claude or Codex.

.DESCRIPTION
    Reads 'agent' ('claude' or 'codex'; default 'claude') from .orchestration/orchestration-config.json and runs
    slice-claude.ps1 or slice-codex.ps1 with the same arguments. The task is given by id: CARD-40, card-040 or 40.
    See those scripts for what each verb does.

.EXAMPLE
    slice.ps1 start CARD-40
    slice.ps1 logs  card-040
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
. (Join-Path $PSScriptRoot 'repo-root.ps1')
try { $configPath = Join-Path (Get-RepoRoot) '.orchestration/orchestration-config.json' }
catch { Write-Host "FAIL: $($_.Exception.Message)" -ForegroundColor Red; exit 1 }
if (-not (Test-Path $configPath)) { Write-Host "FAIL: config not found: $configPath" -ForegroundColor Red; exit 1 }
$config = Get-Content $configPath -Raw | ConvertFrom-Json
$agent = if ($config.PSObject.Properties['agent']) { $config.agent } else { 'claude' }
if ($agent -notin 'claude', 'codex') { Write-Host "FAIL: orchestration-config.json 'agent' must be 'claude' or 'codex', got '$agent'" -ForegroundColor Red; exit 1 }

& (Join-Path $PSScriptRoot "slice-$agent.ps1") @PSBoundParameters
exit $LASTEXITCODE
