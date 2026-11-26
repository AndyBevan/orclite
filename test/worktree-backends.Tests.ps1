# How worktrees are made on start: the git-wt-ps1 backend, the post-worktree-create hook, branchPrefix and baseDir, and
# the git-wt (Worktrunk) backend (skipped when git-wt is not installed). Run through run-tests.ps1.
BeforeDiscovery {
    $hasWorktrunk = [bool](Get-Command git-wt -ErrorAction SilentlyContinue)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'orclite-test-helpers.ps1')
    New-OrcliteRepo
}

AfterAll { Remove-ScratchRepo }

Describe "worktree backends [$env:ORCLITE_FLAVOR]" {
    BeforeEach { Set-Location $OrcliteTest.Repo }

    AfterEach { Reset-Workers }

    # The default worktree backend, called through its shim as git-wt would be.
    Describe 'default backend (git-wt-ps1 or git-wt-sh): switch, list, remove' {
        BeforeAll {
            Set-Hook $RecordingHook
            $backend = "$WrangleScripts/git-wt-ps1-compat.ps1"
            $path = Join-Path $OrcliteTest.Root 'wt-backend'
            $switched = Invoke-Script $backend @('-C', $OrcliteTest.Repo, 'switch', 'backend-test', '--create', '--base', 'main', '--path', $path, '--no-cd', '--format', 'json')
        }

        AfterAll {
            git branch -D backend-test 2>$null | Out-Null
        }

        It 'switch exits 0 and prints the path as JSON' {
            $switched.Code | Should -Be 0
            Test-SamePath (($switched.Text | ConvertFrom-Json).path) $path | Should -BeTrue
        }

        It 'switch made the branch' { git branch --list backend-test | Should -Not -BeNullOrEmpty }

        It 'switch ran the hook' { Test-Path (Join-Path $path 'hook-ran.txt') | Should -BeTrue }

        It 'list shows the main checkout first, then the new worktree' {
            $r = Invoke-Script $backend @('-C', $OrcliteTest.Repo, 'list', '--format', 'json')
            $items = @(($r.Text | ConvertFrom-Json).items)
            $items.Count | Should -BeGreaterOrEqual 2
            $items[0].worktree.main | Should -BeTrue
            $items[1].branch | Should -Be 'backend-test'
        }

        It 'remove refuses a worktree with untracked files' {
            $r = Invoke-Script $backend @('-C', $OrcliteTest.Repo, 'remove', $path, '--foreground', '--no-delete-branch', '--format', 'json')
            $r.Code | Should -Not -Be 0
            Test-Path $path | Should -BeTrue
        }

        It 'remove exits 0 and the worktree is gone, and --no-delete-branch keeps the branch' {
            Remove-Item (Join-Path $path 'hook-ran.txt')
            $r = Invoke-Script $backend @('-C', $OrcliteTest.Repo, 'remove', $path, '--foreground', '--no-delete-branch', '--format', 'json')
            $r.Code | Should -Be 0
            Test-Path $path | Should -BeFalse
            git branch --list backend-test | Should -Not -BeNullOrEmpty
        }
    }

    Describe 'default backend: a failing hook' {
        It 'makes switch exit nonzero' {
            Set-Hook 'exit 1'
            $path = Join-Path $OrcliteTest.Root 'wt-backend-fail'
            $r = Invoke-Script "$WrangleScripts/git-wt-ps1-compat.ps1" @('-C', $OrcliteTest.Repo, 'switch', 'backend-fail', '--create', '--base', 'main', '--path', $path, '--no-cd', '--format', 'json')
            git worktree remove --force --force $path 2>$null
            git branch -D backend-fail 2>$null | Out-Null
            $r.Code | Should -Not -Be 0
        }
    }

    Describe 'Codex start' {
        It 'runs the hook in the new worktree' {
            Set-Hook $RecordingHook
            $r = Start-CodexWorker
            $r.Code | Should -Be 0 -Because $r.Text
            $marker = Join-Path (Get-CodexWorktree) 'hook-ran.txt'
            Test-Path $marker | Should -BeTrue
            $parts = (Get-Content $marker -Raw).Trim().Split('|')
            Test-SamePath $parts[0] (Get-CodexWorktree) | Should -BeTrue
            Test-SamePath $parts[1] $OrcliteTest.Repo | Should -BeTrue
        }

        It 'a failing hook cleans up the worktree and branch' {
            Set-Hook 'exit 1'
            $r = Start-CodexWorker
            $r.Code | Should -Not -Be 0
            Test-Path (Get-CodexWorktree) | Should -BeFalse
            git branch --list card-001-codex | Should -BeNullOrEmpty
        }

        It 'still succeeds with no hook script' {
            Remove-Hook
            $r = Start-CodexWorker
            $r.Code | Should -Be 0 -Because $r.Text
            Test-Path (Get-CodexWorktree) | Should -BeTrue
        }
    }

    Describe 'Claude start' {
        It 'makes the worktree and runs the hook in it' {
            Set-Hook $RecordingHook
            $r = Start-ClaudeWorker
            $r.Code | Should -Be 0 -Because $r.Text
            Test-Path (Get-ClaudeWorktree) | Should -BeTrue
            Test-Path (Join-Path (Get-ClaudeWorktree) 'hook-ran.txt') | Should -BeTrue
        }

        It 'worktree.branchPrefix sets the branch name' {
            Set-WorktreeValue 'branchPrefix' 'custom-'
            Set-Hook ''
            $r = Start-ClaudeWorker
            $r.Code | Should -Be 0 -Because $r.Text
            $found = git branch --list custom-card-001
            git worktree remove --force --force (Get-ClaudeWorktree) 2>$null
            git branch -D custom-card-001 2>$null | Out-Null
            $found | Should -Not -BeNullOrEmpty
        }
    }

    Describe 'worktree.baseDir' {
        It 'sets where Claude and Codex worktrees go' {
            Set-WorktreeValue 'baseDir' '../{repo}.custom'
            Set-Hook ''
            $base = Join-Path (Split-Path $OrcliteTest.Repo -Parent) "$(Split-Path $OrcliteTest.Repo -Leaf).custom"
            $claude = Join-Path $base 'card-001'
            $codex = Join-Path $base 'card-001-codex'
            $rClaude = Start-ClaudeWorker
            $rCodex = Start-CodexWorker
            $claudeMade = Test-Path $claude
            $codexMade = Test-Path $codex
            git worktree remove --force --force $claude 2>$null
            git worktree remove --force --force $codex 2>$null
            $rClaude.Code | Should -Be 0 -Because $rClaude.Text
            $claudeMade | Should -BeTrue
            $rCodex.Code | Should -Be 0 -Because $rCodex.Text
            $codexMade | Should -BeTrue
        }
    }

    Describe 'Worktrunk (git-wt) backend' -Skip:(-not $hasWorktrunk) {
        It 'runs the hook in the new worktree' {
            Use-Worktrunk $RecordingHook
            $r = Start-CodexWorker
            $r.Code | Should -Be 0 -Because $r.Text
            Test-Path (Get-CodexWorktree) | Should -BeTrue
            Test-Path (Join-Path (Get-CodexWorktree) 'hook-ran.txt') | Should -BeTrue
        }

        It 'a failing hook cleans up the worktree and branch' {
            Use-Worktrunk 'exit 1'
            $r = Start-CodexWorker
            $r.Code | Should -Not -Be 0
            Test-Path (Get-CodexWorktree) | Should -BeFalse
            git branch --list card-001-codex | Should -BeNullOrEmpty
        }
    }
}
