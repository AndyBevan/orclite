<#
.SYNOPSIS
    Install what orclite's tests need: Pester 5 (current user), if no Pester 5 or later is installed.
    With -Lint, also install what eng/lint.ps1 needs: ShellCheck (winget on Windows) and PSScriptAnalyzer (current user).
.EXAMPLE
    pwsh eng/dev-install.ps1 -DryRun
    pwsh eng/dev-install.ps1 -Lint
#>
#requires -Version 7.3
param(
    # Print what would be installed and change nothing.
    [switch]$DryRun,

    # Also install the lint tools (ShellCheck, PSScriptAnalyzer).
    [switch]$Lint
)

$ErrorActionPreference = 'Stop'

function Install-LintTools {
    if (-not (Get-Command shellcheck -ErrorAction SilentlyContinue)) {
        if ($DryRun) { Write-Host 'would run: winget install --id koalaman.shellcheck -e' }
        elseif ($IsWindows) {
            winget install --id koalaman.shellcheck -e
            if ($LASTEXITCODE -ne 0) { throw "winget could not install ShellCheck (exit $LASTEXITCODE)" }
            Write-Host 'ShellCheck installed (open a new terminal for PATH)'
        }
        else { Write-Host 'Install ShellCheck with your package manager (brew install shellcheck, apt install shellcheck)' }
    } else { Write-Host 'ShellCheck is already installed' }
    if (-not (Get-Module PSScriptAnalyzer -ListAvailable)) {
        if ($DryRun) { Write-Host 'would run: Install-Module PSScriptAnalyzer -Scope CurrentUser -Force' } else { Install-Module PSScriptAnalyzer -Scope CurrentUser -Force; Write-Host 'PSScriptAnalyzer installed' }
    } else { Write-Host 'PSScriptAnalyzer is already installed' }
}

& (Join-Path $PSScriptRoot 'hooks/hooks-install.ps1') -DryRun:$DryRun

$pester = Get-Module Pester -ListAvailable | Where-Object { $_.Version -ge [version]'5.0' } | Sort-Object Version | Select-Object -Last 1
if ($pester) { Write-Host "Pester $($pester.Version) is already installed"; if ($Lint) { Install-LintTools }; exit 0 }

if ($DryRun) { Write-Host 'would run: Install-Module Pester -MinimumVersion 5.0 -Scope CurrentUser -Force -SkipPublisherCheck' }
else { Install-Module Pester -MinimumVersion 5.0 -Scope CurrentUser -Force -SkipPublisherCheck; Write-Host 'Pester installed' }
if ($Lint) { Install-LintTools }
