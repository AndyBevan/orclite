<#
.SYNOPSIS
    Run orclite's Pester tests (every *.Tests.ps1 in this folder) against the ps1 scripts, the sh scripts, or both. Starts no real worker.
.DESCRIPTION
    Needs git, the `backlog` CLI and Pester 5 (eng/dev-install.ps1 installs it). Each test file installs orclite into a
    scratch repo under the temp folder and runs the launchers against the fake claude and codex in test/fixtures.
    The Worktrunk tests are skipped if git-wt is not installed. Exit code 0 when every test passed.

    The same tests run for either flavor (ORCLITE_FLAVOR, set here). The sh flavor needs bash, jq and Linux or macOS. From
    Windows it runs in WSL: the repo is copied into the distro's own filesystem (git is slow on /mnt/c and a Windows checkout
    has CRLF line endings and no executable bit), the line endings and the executable bit are put right, and Linux pwsh runs
    this script there. The distro needs git, jq, node with the backlog CLI, pwsh and Pester.
.EXAMPLE
    pwsh test/run-tests.ps1                       # ps1 on Windows, sh on Linux/macOS
    pwsh test/run-tests.ps1 -Flavor both          # ps1 here, then sh in WSL
    pwsh test/run-tests.ps1 -Flavor sh -Path test/wrangle-clean-remote.Tests.ps1
#>
#requires -Version 7.3
param(
    # One test file (or folder) instead of all of them.
    [string]$Path = $PSScriptRoot,

    # Which scripts to test. Default: ps1 on Windows, sh elsewhere.
    [ValidateSet('ps1', 'sh', 'both')][string]$Flavor = $(if ($IsWindows) { 'ps1' } else { 'sh' }),

    # The WSL distro for the sh flavor on Windows. Default: the first one that is not docker-desktop.
    [string]$Distro,

    # How many test files run at once, each in its own pwsh process. 1 runs them all in one Pester run. Process starts and git calls
    # are slow on Windows and the files do not depend on each other, so running them side by side is much quicker there.
    [ValidateRange(1, 64)][int]$Parallel = [Math]::Min([Environment]::ProcessorCount, 8)
)

# No $ErrorActionPreference = 'Stop' here: Pester inherits it, and a test that tolerates a non-terminating error would fail.
$repoRoot = Split-Path $PSScriptRoot -Parent

# On Windows the git on PATH is a small launcher (cmd\git.exe) that starts the real git.exe, so every git call starts two
# processes. The tests make hundreds of calls: putting the real one first on PATH (tests and the scripts they run inherit it)
# makes each call about 15 ms quicker. Does nothing if the real git.exe is not where git's exec path says.
if ($IsWindows) {
    $realGit = Join-Path (git --exec-path) '../../bin/git.exe'
    if (Test-Path $realGit) { $env:PATH = (Split-Path (Resolve-Path $realGit)) + ';' + $env:PATH }
}

# Runs each test file in its own pwsh process, $Parallel at a time, and prints each file's output as one block as soon as that
# file finishes (so the log shows progress), not in file order. Returns how many files failed.
function Invoke-LocalParallel([string]$Which, [string[]]$Files) {
    $self = $PSCommandPath
    $bad = 0
    $Files | ForEach-Object -ThrottleLimit $Parallel -Parallel {
        $text = & pwsh -NoProfile -File $using:self -Flavor $using:Which -Path $_ -Parallel 1 2>&1 | Out-String
        [pscustomobject]@{ File = $_; Text = $text; Code = $LASTEXITCODE }
    } | ForEach-Object {
        Write-Host $_.Text.TrimEnd()
        Write-Host "--- finished $(Split-Path $_.File -Leaf) ($($_.Code -eq 0 ? 'passed' : 'FAILED'))" -ForegroundColor ($_.Code -eq 0 ? 'Green' : 'Red')
        if ($_.Code -ne 0) { $bad++ }
    }
    $bad
}

# Runs Pester here for one flavor. Returns how many tests, blocks and containers failed (how many files, when run in parallel).
function Invoke-Local([string]$Which) {
    if ($Parallel -gt 1 -and (Test-Path $Path -PathType Container)) {
        $files = @(Get-ChildItem $Path -Filter '*.Tests.ps1' | Sort-Object Name | ForEach-Object FullName)
        if ($files.Count -gt 1) { return (Invoke-LocalParallel $Which $files) }
    }
    $before = $env:ORCLITE_FLAVOR
    $env:ORCLITE_FLAVOR = $Which
    try {
        Import-Module Pester -MinimumVersion 5.0 -ErrorAction Stop
        $config = New-PesterConfiguration
        $config.Run.Path = $Path
        $config.Run.PassThru = $true
        $config.Output.Verbosity = 'Detailed'
        $result = Invoke-Pester -Configuration $config
        [int]($result.FailedCount + $result.FailedBlocksCount + $result.FailedContainersCount)
    }
    finally { $env:ORCLITE_FLAVOR = $before }
}

# Runs the sh flavor in WSL. Returns the exit code of Linux pwsh running this script.
function Invoke-InWsl {
    if (-not $Distro) {
        $previous = [Console]::OutputEncoding
        [Console]::OutputEncoding = [Text.Encoding]::Unicode   # wsl.exe writes UTF-16
        $script:Distro = wsl -l -q | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notmatch '^docker-desktop' } | Select-Object -First 1
        [Console]::OutputEncoding = $previous
        if (-not $Distro) { throw 'no WSL distro for the sh flavor (it needs git, jq, node with the backlog CLI, pwsh and Pester)' }
    }
    $src = (wsl -d $Distro -u root -- wslpath -a ($repoRoot -replace '\\', '/')).Trim()
    $relative = if ($Path -eq $PSScriptRoot) { 'test' } else { [IO.Path]::GetRelativePath($repoRoot, (Resolve-Path $Path).Path) -replace '\\', '/' }
    # Only what the tests use is copied. WSL appends the Windows PATH, which has a Windows-only backlog shim and git, so the
    # /mnt entries are dropped. The script is sent on stdin with LF endings (a CRLF script breaks bash); the last line is a
    # comment because PowerShell adds a CRLF after piped text.
    $script = @'
set -e
dest=~/orclite-test
rm -rf "$dest" && mkdir -p "$dest"
cd "$SRC" && cp -r skills eng test "$dest"/
cd "$dest"
find . -type f \( -name '*.sh' -o -name '*.md' -o -name '*.json' -o -name '*.yml' -o -name '*.toml' -o -name claude -o -name codex \) -exec sed -i 's/\r$//' {} +
find . -type f \( -name '*.sh' -o -path './test/fixtures/fakebin-sh/*' \) -exec chmod +x {} +
export PATH=$(printf '%s' "$PATH" | tr ':' '\n' | grep -v '^/mnt/' | paste -sd: -)
pwsh -NoProfile -File test/run-tests.ps1 -Flavor sh -Path "$REL"
'@
    $script = "SRC='$src'`nREL='$relative'`n" + $script + "`n# end"
    ($script -replace "`r`n", "`n") | wsl -d $Distro -u root -- bash -s | Out-Host
    [int]$LASTEXITCODE
}

$failed = 0
if ($Flavor -in 'ps1', 'both') { $failed += Invoke-Local 'ps1' }
if ($Flavor -in 'sh', 'both') { $failed += if ($IsWindows) { Invoke-InWsl } else { Invoke-Local 'sh' } }
Write-Host ($failed ? "FAILED ($failed)" : 'ALL PASSED') -ForegroundColor ($failed ? 'Red' : 'Green')
exit [int]($failed -gt 0)
