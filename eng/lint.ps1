<#
.SYNOPSIS
    Lint every shell and PowerShell script with ShellCheck and PSScriptAnalyzer. Changes nothing. Not part of pre-release.ps1 (yet).
.DESCRIPTION
    Prints each finding, then a count per tool and the rules behind them. Exit 1 if there is any finding or a tool is missing.
    Install: ShellCheck (winget install koalaman.shellcheck, or brew/apt install shellcheck) and
             PSScriptAnalyzer (Install-Module PSScriptAnalyzer -Scope CurrentUser).
.EXAMPLE
    pwsh eng/lint.ps1
#>
#requires -Version 7.3
param(
    # The repo root.
    [string]$Root = (Split-Path $PSScriptRoot -Parent)
)

$failed = $false
$files = git -C $Root ls-files

# ShellCheck: the .sh files and the extensionless fake agents in test/fixtures/fakebin-sh.
if (Get-Command shellcheck -ErrorAction SilentlyContinue) {
    $sh = $files | Where-Object { $_ -like '*.sh' -or $_ -like 'test/fixtures/fakebin-sh/*' } | ForEach-Object { Join-Path $Root $_ }
    # SC1091 (cannot follow a sourced file) is off: the scripts source their siblings by a path built at run time.
    $out = & shellcheck --format=gcc --exclude=SC1091 @sh 2>&1
    $n = @($out | Where-Object { $_ }).Count
    $out | ForEach-Object { Write-Host $_ }
    Write-Host "ShellCheck: $n finding(s) in $($sh.Count) files" -ForegroundColor ($n ? 'Yellow' : 'Green')
    if ($n) { $failed = $true; $out | ForEach-Object { if ($_ -match '\[(SC\d+)\]') { $Matches[1] } } | Group-Object | Sort-Object Count -Descending | ForEach-Object { Write-Host ("  {0,4}  {1}" -f $_.Count, $_.Name) } }
} else { Write-Host 'ShellCheck not found (winget install koalaman.shellcheck)' -ForegroundColor Red; $failed = $true }

# PSScriptAnalyzer: every tracked .ps1, with the rules in PSScriptAnalyzerSettings.psd1.
if (Get-Module PSScriptAnalyzer -ListAvailable) {
    $ps = $files | Where-Object { $_ -like '*.ps1' } | ForEach-Object { Join-Path $Root $_ }
    # Pester tests set variables in BeforeAll and use them inside It blocks, which the analyzer can't follow: no unused-variable rule there, and the shared test state is global on purpose.
    $base = Import-PowerShellDataFile (Join-Path $PSScriptRoot 'PSScriptAnalyzerSettings.psd1')
    $res = $ps | ForEach-Object {
        $settings = @{ Severity = $base.Severity; ExcludeRules = @($base.ExcludeRules) }
        if ($_ -match '[\\/]test[\\/]') { $settings.ExcludeRules += 'PSUseDeclaredVarsMoreThanAssignments', 'PSAvoidGlobalVars' }
        Invoke-ScriptAnalyzer -Path $_ -Settings $settings
    }
    $res | ForEach-Object { Write-Host "$($_.ScriptName):$($_.Line) [$($_.RuleName)] $($_.Message)" }
    $n = @($res).Count
    Write-Host "PSScriptAnalyzer: $n finding(s) in $($ps.Count) files" -ForegroundColor ($n ? 'Yellow' : 'Green')
    if ($n) { $failed = $true; $res | Group-Object RuleName | Sort-Object Count -Descending | ForEach-Object { Write-Host ("  {0,4}  {1}" -f $_.Count, $_.Name) } }
} else { Write-Host 'PSScriptAnalyzer not found (Install-Module PSScriptAnalyzer -Scope CurrentUser)' -ForegroundColor Red; $failed = $true }

exit ($failed ? 1 : 0)
