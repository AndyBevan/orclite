<#
.SYNOPSIS
    Install what orclite's tests need: Pester 5 (current user), if no Pester 5 or later is installed.
.EXAMPLE
    pwsh eng/dev-install.ps1 -DryRun
#>
#requires -Version 7.3
param(
    # Print what would be installed and change nothing.
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

$pester = Get-Module Pester -ListAvailable | Where-Object { $_.Version -ge [version]'5.0' } | Sort-Object Version | Select-Object -Last 1
if ($pester) { Write-Host "Pester $($pester.Version) is already installed"; exit 0 }

if ($DryRun) { Write-Host 'would run: Install-Module Pester -MinimumVersion 5.0 -Scope CurrentUser -Force -SkipPublisherCheck'; exit 0 }
Install-Module Pester -MinimumVersion 5.0 -Scope CurrentUser -Force -SkipPublisherCheck
Write-Host 'Pester installed'
