<#
.SYNOPSIS
    Run the kit's Pester tests (every *.Tests.ps1 in this folder) against the ps1 scripts, the sh scripts, or both. Starts no real worker.
.DESCRIPTION
    Needs git, the `backlog` CLI and Pester 5 (eng/dev-install.ps1 installs it). Each test file installs the kit into a
    scratch repo under the temp folder and runs the launchers against the fake claude and codex in test/fixtures.
    The Worktrunk tests are skipped if git-wt is not installed. Exit code 0 when every test passed.

    The same tests run for either flavour (KIT_FLAVOR, set here). The sh flavour needs bash, jq and Linux or macOS. From
    Windows it runs in WSL: the repo is copied into the distro's own filesystem (git is slow on /mnt/c and a Windows checkout
    has CRLF line endings and no executable bit), the line endings and the executable bit are put right, and Linux pwsh runs
    this script there. The distro needs git, jq, node with the backlog CLI, pwsh and Pester: see poc/setup-wsl.ps1 in the
    moonkit repo, which builds one.
.EXAMPLE
    pwsh test/run-tests.ps1                       # ps1 on Windows, sh on Linux/macOS
    pwsh test/run-tests.ps1 -Flavor both          # ps1 here, then sh in WSL
    pwsh test/run-tests.ps1 -Flavor sh -Path test/slice-clean-remote.Tests.ps1
#>
#requires -Version 7.3
param(
    # One test file (or folder) instead of all of them.
    [string]$Path = $PSScriptRoot,

    # Which scripts to test. Default: ps1 on Windows, sh elsewhere.
    [ValidateSet('ps1', 'sh', 'both')][string]$Flavor = $(if ($IsWindows) { 'ps1' } else { 'sh' }),

    # The WSL distro for the sh flavour on Windows. Default: the first one that is not docker-desktop.
    [string]$Distro
)

# No $ErrorActionPreference = 'Stop' here: Pester inherits it, and a test that tolerates a non-terminating error would fail.
$repoRoot = Split-Path $PSScriptRoot -Parent

# Runs Pester here for one flavour. Returns how many tests, blocks and containers failed.
function Invoke-Local([string]$Which) {
    $before = $env:KIT_FLAVOR
    $env:KIT_FLAVOR = $Which
    try {
        Import-Module Pester -MinimumVersion 5.0 -ErrorAction Stop
        $config = New-PesterConfiguration
        $config.Run.Path = $Path
        $config.Run.PassThru = $true
        $config.Output.Verbosity = 'Detailed'
        $result = Invoke-Pester -Configuration $config
        [int]($result.FailedCount + $result.FailedBlocksCount + $result.FailedContainersCount)
    }
    finally { $env:KIT_FLAVOR = $before }
}

# Runs the sh flavour in WSL. Returns the exit code of Linux pwsh running this script.
function Invoke-InWsl {
    if (-not $Distro) {
        $previous = [Console]::OutputEncoding
        [Console]::OutputEncoding = [Text.Encoding]::Unicode   # wsl.exe writes UTF-16
        $script:Distro = wsl -l -q | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notmatch '^docker-desktop' } | Select-Object -First 1
        [Console]::OutputEncoding = $previous
        if (-not $Distro) { throw 'no WSL distro for the sh flavour (see poc/setup-wsl.ps1)' }
    }
    $src = (wsl -d $Distro -u root -- wslpath -a ($repoRoot -replace '\\', '/')).Trim()
    $relative = if ($Path -eq $PSScriptRoot) { 'test' } else { [IO.Path]::GetRelativePath($repoRoot, (Resolve-Path $Path).Path) -replace '\\', '/' }
    # Only what the tests use is copied. WSL appends the Windows PATH, which has a Windows-only backlog shim and git, so the
    # /mnt entries are dropped. The script is sent on stdin with LF endings (a CRLF script breaks bash); the last line is a
    # comment because PowerShell adds a CRLF after piped text.
    $script = @'
set -e
dest=~/orchestrator-lite-test
rm -rf "$dest" && mkdir -p "$dest"
cd "$SRC" && cp -r files test install.ps1 install.sh backlog-config.yml "$dest"/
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
