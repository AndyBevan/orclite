<#
.SYNOPSIS
    Check every tracked text file uses LF line endings. Read-only; exit 1 if any does not.
.DESCRIPTION
    Uses `git ls-files --eol`. A file fails if its committed copy (index) or its copy on disk (working tree) has CRLF or
    mixed endings. Binary files are ignored. .gitattributes makes git check files out as LF, so a failure here means a
    file was committed with CRLF, or a copy on disk was changed after checkout.
.EXAMPLE
    pwsh eng/release/validate-line-endings.ps1
#>
#requires -Version 7.3
param(
    # The repo root.
    [string]$Root = (Split-Path $PSScriptRoot -Parent | Split-Path -Parent)
)

$ErrorActionPreference = 'Stop'

# One entry per tracked file whose index or working-tree endings are not plain LF.
# A line of `git ls-files --eol` looks like: "i/lf    w/crlf  attr/text=auto eol=lf	path".
function Get-BadLineEndingFile {
    foreach ($line in git -C $Root ls-files --eol) {
        if ($line -notmatch '^i/(\S+)\s+w/(\S+)\s+attr/[^\t]*\t(.+)$') { continue }
        $index, $work, $path = $Matches[1], $Matches[2], $Matches[3]
        $bad = @($index, $work) | Where-Object { $_ -in 'crlf', 'mixed' }
        if ($bad) { [pscustomobject]@{ Path = $path; Index = $index; WorkingTree = $work } }
    }
}

$files = @(Get-BadLineEndingFile)
if ($LASTEXITCODE -ne 0) { throw 'git ls-files --eol failed' }
if ($files) {
    $files | ForEach-Object { Write-Host "FAIL $($_.Path): index $($_.Index), working tree $($_.WorkingTree) (want lf)" }
    Write-Host "validate-line-endings: FAILED ($($files.Count) file(s))"
    exit 1
}
Write-Host 'validate-line-endings: OK'
exit 0
