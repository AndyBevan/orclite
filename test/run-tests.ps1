<#
.SYNOPSIS
    Run the kit's Pester 5 tests (every *.Tests.ps1 in this folder). Starts no real worker.
.DESCRIPTION
    Needs git, the `backlog` CLI and Pester 5 (eng/dev-install.ps1 installs it). Each test file installs the kit into a
    scratch repo under the temp folder and runs the launchers against the fake claude and codex in test/fixtures/fakebin.
    The Worktrunk tests are skipped if git-wt is not installed. Exit code 0 when every test passed.
.EXAMPLE
    pwsh test/run-tests.ps1
    pwsh test/run-tests.ps1 -Path test/slice-clean-remote.Tests.ps1
#>
#requires -Version 7.3
param(
    # One test file (or folder) instead of all of them.
    [string]$Path = $PSScriptRoot
)

Import-Module Pester -MinimumVersion 5.0 -ErrorAction Stop
$config = New-PesterConfiguration
$config.Run.Path = $Path
$config.Run.Exit = $true
$config.Output.Verbosity = 'Detailed'
Invoke-Pester -Configuration $config
