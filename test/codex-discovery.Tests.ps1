# Which Codex CLI wrangle-codex.ps1 runs on Windows: whatever typing `codex` would, be it a standalone codex.exe,
# npm's shims, a lone .cmd or .ps1, or the first of several on PATH. Run through run-tests.ps1. Windows ps1 only: the sh script takes whatever `command -v codex` finds.
# Each fake records which one ran in calls.log where in cwd.log and what it was sent in stdin.log. Real Codex folders are taken off PATH, so no real agent can start.
BeforeDiscovery {
    $skip = -not $IsWindows -or $env:ORCLITE_FLAVOR -eq 'sh'
}

Describe 'Codex CLI discovery' -Skip:$skip {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'orclite-test-helpers.ps1')
        New-OrcliteRepo

        $clis = Join-Path $OrcliteTest.Root 'clis'
        $standalone = Join-Path $clis 'standalone'
        $npm = Join-Path $clis 'npm'
        $tools = Join-Path $clis 'tools'
        $cmdOnly = Join-Path $clis 'cmd-only'
        $ps1Only = Join-Path $clis 'ps1-only'
        $log = Join-Path $clis 'calls.log'
        $stdin = Join-Path $clis 'stdin.log'
        $cwd = Join-Path $clis 'cwd.log'
        New-Item -ItemType Directory $standalone, $npm, $cmdOnly, $ps1Only, $tools | Out-Null

        # codex.exe has to be a real executable: compile one with the C# compiler that comes with Windows.
        $source = Join-Path $clis 'codex.cs'
        Set-Content $source @'
using System;
using System.IO;
class Codex {
    static void Main(string[] args) {
        File.AppendAllText(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, @"..\calls.log"), "exe " + string.Join(" ", args) + "\r\n");
        File.WriteAllText(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, @"..\stdin.log"), Console.In.ReadToEnd());
        File.WriteAllText(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, @"..\cwd.log"), Environment.CurrentDirectory);
        Console.WriteLine("{\"type\":\"thread.started\",\"thread_id\":\"thread-1\"}");
    }
}
'@
        $csc = Join-Path $env:WINDIR 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
        & $csc -nologo "-out:$(Join-Path $standalone 'codex.exe')" $source | Out-Host
        if ($LASTEXITCODE -ne 0) { throw 'could not compile the fake codex.exe' }

        # What `npm i -g` leaves: a shell script with no extension, codex.cmd and codex.ps1. PowerShell runs the .ps1.
        $ps1Fake = @'
Add-Content "$PSScriptRoot/../calls.log" "ps1 $args"
[Console]::In.ReadToEnd() | Set-Content "$PSScriptRoot/../stdin.log"
(Get-Location).Path | Set-Content "$PSScriptRoot/../cwd.log"
'{"type":"thread.started","thread_id":"thread-1"}'
'@
        $cmdFake = @'
@echo off
echo cmd %*>>"%~dp0..\calls.log"
findstr "^" >"%~dp0..\stdin.log"
cd >"%~dp0..\cwd.log"
echo {"type":"thread.started","thread_id":"thread-1"}
'@
        Set-Content (Join-Path $npm 'codex') '#!/bin/sh'
        foreach ($dir in $npm, $ps1Only) { Set-Content (Join-Path $dir 'codex.ps1') $ps1Fake }
        foreach ($dir in $npm, $cmdOnly) { Set-Content (Join-Path $dir 'codex.cmd') $cmdFake }

        # A real Codex may share its folder with backlog and node, so reach those through shims.
        foreach ($name in 'backlog', 'node') {
            $real = (Get-Command $name -CommandType Application -All | Where-Object Extension -In '.exe', '.cmd' | Select-Object -First 1).Source
            Set-Content (Join-Path $tools "$name.cmd") "@`"$real`" %*"
        }
        $basePath = @($tools) + @($OrcliteTest.OriginalPath -split ';' | Where-Object { $_ -and -not (Test-Path (Join-Path $_ 'codex*')) }) -join ';'

        function Set-CliPath([string[]]$Installed) {
            $folders = @{ exe = $standalone; npm = $npm; cmd = $cmdOnly; ps1 = $ps1Only }
            $dirs = @($Installed | ForEach-Object { $folders[$_] })
            $env:PATH = ($dirs + $basePath) -join ';'
        }

        # Waits for the background worker to finish, then returns what the fakes recorded.
        function Get-Calls {
            $pidFile = Join-Path $OrcliteTest.Repo '.git/wrangle-workers/card-001/pid.txt'
            Wait-Process -Id ([int](Get-Content $pidFile)[0]) -Timeout 30 -ErrorAction SilentlyContinue
            Get-Content $log
        }
    }

    AfterAll { Remove-ScratchRepo }

    BeforeEach {
        Set-Location $OrcliteTest.Repo
        Set-Hook ''
        Remove-Item $log -ErrorAction SilentlyContinue
    }
    AfterEach { Reset-Workers }

    It 'starts and resumes with <name>' -ForEach @(
        @{ name = 'only codex.exe'; installed = @('exe'); expected = 'exe' }
        @{ name = 'only the npm install'; installed = @('npm'); expected = 'ps1' }
        @{ name = 'only a codex.cmd'; installed = @('cmd'); expected = 'cmd' }
        @{ name = 'only a codex.ps1'; installed = @('ps1'); expected = 'ps1' }
        @{ name = 'both, codex.exe first on PATH'; installed = @('exe', 'npm'); expected = 'exe' }
        @{ name = 'both, npm first on PATH'; installed = @('npm', 'exe'); expected = 'ps1' }
    ) {
        Set-CliPath $installed

        $r = Start-CodexWorker
        $r.Code | Should -Be 0 -Because $r.Text
        @(Get-Calls) | Should -HaveCount 1
        @(Get-Calls)[0] | Should -Match "^$expected exec --json "
        Get-Content $stdin -Raw | Should -Match 'CARD-001'
        Test-SamePath (Get-Content $cwd) (Get-CodexWorktree) | Should -BeTrue

        Remove-Item $log
        $r = Invoke-Wrangle 'resume', 'CARD-001'
        $r.Code | Should -Be 0 -Because $r.Text
        @(Get-Calls) | Should -HaveCount 1
        @(Get-Calls)[0] | Should -Match "^$expected exec resume .* thread-1 -"
        Get-Content $stdin -Raw | Should -Match '^continue'
        Test-SamePath (Get-Content $cwd) (Get-CodexWorktree) | Should -BeTrue
    }

    It 'names the Codex CLI, not an extension, when there is none' {
        Set-CliPath @()
        $r = Start-CodexWorker
        $r.Code | Should -Not -Be 0
        $r.Text | Should -Match 'Codex CLI \(codex\) not on PATH'
        $r.Text | Should -Not -Match 'codex\.(cmd|exe)'
    }
}
