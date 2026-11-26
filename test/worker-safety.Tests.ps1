# What `done` and `clean` refuse to remove: a worktree with uncommitted changes
# (untracked, edited, staged), an unmerged HEAD or branch, a working session, an unreadable session list, a card that is
# not Done or not pushed, a failed fetch. Each test gets a fresh finished Claude worker (card Done on main, fake idle
# session, every claude call logged). Run through run-tests.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'orclite-test-helpers.ps1')
    New-OrcliteRepo
    # Ignored files in a worktree are not "uncommitted changes".
    Set-Content .gitignore 'ignored-runtime/'
    git add .gitignore
    git commit -q -m 'ignore runtime files'
    $branch = 'worktree-card-001'
    # Session removal and stopping are what a refused done or clean must not do.
    function Test-SessionTouched { (Get-ClaudeLog) -match '(?m)^(rm|stop)\s' }
}

AfterAll { Remove-ScratchRepo }

Describe "worker safety [$env:ORCLITE_FLAVOR]" {
    BeforeEach { Set-Location $OrcliteTest.Repo }

    AfterEach {
        Undo-CardDone
        Reset-Workers
        Clear-FakeEnv
    }

    Describe 'without an origin (merged means merged into local main)' {
        BeforeEach { Start-FinishedClaudeWorker; $wt = Get-ClaudeWorktree }

        It 'a clean, merged worktree is reported as removable in a dry run and left in place' {
            $r = Invoke-WrangleClaude 'clean', '-DryRun'
            $r.Code | Should -Be 0
            $r.Text | Should -Match 'remove card-001'
            Test-Path $wt | Should -BeTrue
            Test-SessionTouched | Should -BeFalse
        }

        It 'done removes a worktree holding ignored files, then the branch, then the session; main''s ignored files stay' {
            New-Item -ItemType Directory (Join-Path $wt 'ignored-runtime') | Out-Null
            Set-Content (Join-Path $wt 'ignored-runtime/runtime.txt') 'ignored runtime data'
            New-Item -ItemType Directory (Join-Path $OrcliteTest.Repo 'ignored-runtime') -Force | Out-Null
            Set-Content (Join-Path $OrcliteTest.Repo 'ignored-runtime/main.txt') 'main data'
            $r = Invoke-WrangleClaude 'done', 'CARD-001'
            $r.Code | Should -Be 0 -Because $r.Text
            Test-Path $wt | Should -BeFalse
            git branch --list $branch | Should -BeNullOrEmpty
            Get-ClaudeLog | Should -Match '(?m)^rm\s'
            Get-Content (Join-Path $OrcliteTest.Repo 'ignored-runtime/main.txt') | Should -Be 'main data'
            Remove-Item (Join-Path $OrcliteTest.Repo 'ignored-runtime') -Recurse -Force
        }

        It 'clean does not treat ignored files as uncommitted changes' {
            New-Item -ItemType Directory (Join-Path $wt 'ignored-runtime') | Out-Null
            Set-Content (Join-Path $wt 'ignored-runtime/runtime.txt') 'ignored runtime data'
            (Invoke-WrangleClaude 'clean', '-DryRun').Text | Should -Match 'remove card-001'
        }

        It 'done refuses an untracked file and leaves the worktree, branch and session' {
            Set-Content (Join-Path $wt 'draft.txt') 'unfinished'
            $r = Invoke-WrangleClaude 'done', 'CARD-001'
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'uncommitted changes'
            Test-Path (Join-Path $wt 'draft.txt') | Should -BeTrue
            git branch --list $branch | Should -Not -BeNullOrEmpty
            Test-SessionTouched | Should -BeFalse
        }

        It 'done refuses a tracked edit' {
            Add-Content (Join-Path $wt 'backlog/config.yml') '# unfinished edit'
            $r = Invoke-WrangleClaude 'done', 'CARD-001'
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'uncommitted changes'
            Test-SessionTouched | Should -BeFalse
        }

        It 'clean skips a tracked edit' {
            Add-Content (Join-Path $wt 'backlog/config.yml') '# unfinished edit'
            (Invoke-WrangleClaude 'clean', '-DryRun').Text | Should -Match 'skip\s+card-001.*uncommitted'
        }

        It 'clean skips a staged change' {
            Add-Content (Join-Path $wt 'backlog/config.yml') '# unfinished edit'
            git -C $wt add backlog/config.yml
            (Invoke-WrangleClaude 'clean', '-DryRun').Text | Should -Match 'skip\s+card-001.*uncommitted'
        }

        It 'clean skips untracked files even when git is configured to hide them' {
            git -C $wt config status.showUntrackedFiles no
            New-Item -ItemType Directory (Join-Path $wt 'notes') | Out-Null
            Set-Content (Join-Path $wt 'notes/draft.txt') 'unfinished work'
            (Invoke-WrangleClaude 'clean', '-DryRun').Text | Should -Match 'skip\s+card-001.*uncommitted'
        }

        It 'clean skips a clean worktree with an unmerged commit, and done refuses it' {
            Set-Content (Join-Path $wt 'feature.txt') 'branch work'
            git -C $wt add feature.txt
            git -C $wt commit -q -m 'unmerged work'
            (Invoke-WrangleClaude 'clean', '-DryRun').Text | Should -Match 'skip\s+card-001.*not merged'
            $r = Invoke-WrangleClaude 'done', 'CARD-001'
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'not merged'
            Test-Path $wt | Should -BeTrue
            Test-SessionTouched | Should -BeFalse
        }

        It 'done refuses a detached worktree whose HEAD is not merged' {
            git -C $wt checkout -q --detach
            git -C $wt commit -q --allow-empty -m 'detached work'
            $r = Invoke-WrangleClaude 'done', 'CARD-001'
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'HEAD is not merged'
            Test-Path $wt | Should -BeTrue
            Test-SessionTouched | Should -BeFalse
        }

        It 'done refuses a working session, and clean skips it' {
            $env:FAKE_STATE = 'working'
            $r = Invoke-WrangleClaude 'done', 'CARD-001'
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'still working'
            (Invoke-WrangleClaude 'clean', '-DryRun').Text | Should -Match 'skip\s+card-001.*still working'
            Test-Path $wt | Should -BeTrue
            Test-SessionTouched | Should -BeFalse
        }

        It 'done stops and keeps the worktree when the session list cannot be read' {
            $env:FAKE_AGENTS_OUT = 'not json'
            $r = Invoke-WrangleClaude 'done', 'CARD-001'
            $r.Code | Should -Not -Be 0
            Test-Path $wt | Should -BeTrue
            git branch --list $branch | Should -Not -BeNullOrEmpty
        }

        It 'done stops and keeps everything when claude agents fails' {
            $env:FAKE_AGENTS_FAIL = '1'
            $r = Invoke-WrangleClaude 'done', 'CARD-001'
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'claude agents'
            Test-Path $wt | Should -BeTrue
            git branch --list $branch | Should -Not -BeNullOrEmpty
            Test-SessionTouched | Should -BeFalse
        }

        It 'clean removes nothing when claude agents fails' {
            $env:FAKE_AGENTS_FAIL = '1'
            $r = Invoke-WrangleClaude 'clean'
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'claude agents'
            Test-Path $wt | Should -BeTrue
            git branch --list $branch | Should -Not -BeNullOrEmpty
            Test-SessionTouched | Should -BeFalse
        }

        It 'clean asks claude for the session list once, however many cards there are' {
            $r = Invoke-WrangleClaude 'clean', '-DryRun'
            $r.Code | Should -Be 0 -Because $r.Text
            @((Get-ClaudeLog) -split "`n" | Where-Object { $_ -match '^agents' }).Count | Should -Be 1
        }

        It 'done -DryRun changes nothing' {
            $r = Invoke-WrangleClaude 'done', 'CARD-001', '-DryRun'
            $r.Code | Should -Be 0
            Test-Path $wt | Should -BeTrue
            git branch --list $branch | Should -Not -BeNullOrEmpty
            Test-SessionTouched | Should -BeFalse
        }

        It 'done reports a failed session removal after the worktree and branch are gone' {
            $env:FAKE_CLAUDE_FAIL = '1'
            $env:FAKE_CLAUDE_FAIL_ONLY = 'rm'   # stop works, so only the session removal fails
            $r = Invoke-WrangleClaude 'done', 'CARD-001'
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'could not remove session'
            Test-Path $wt | Should -BeFalse
            git branch --list $branch | Should -BeNullOrEmpty
        }

        It 'clean keeps the worker when the configured main branch does not exist' {
            Set-ConfigValue 'mainBranch' 'nosuchbranch'
            $r = Invoke-WrangleClaude 'clean'
            $r.Text | Should -Match 'skip\s+card-001.*not merged'
            Test-Path $wt | Should -BeTrue
            git branch --list $branch | Should -Not -BeNullOrEmpty
            Test-SessionTouched | Should -BeFalse
        }

        It 'clean finds the repository from the script, whatever folder it is run from' {
            Push-Location $OrcliteTest.Root
            try { $r = Invoke-Script (Join-Path $OrcliteTest.Repo "$WrangleScripts/wrangle-claude.ps1") @('clean', '-DryRun') }
            finally { Pop-Location }
            $r.Text | Should -Match 'remove card-001'
        }

        It 'clean fails when the config has no tasksDir' {
            Set-Content .orclite/config.json '{}'
            $r = Invoke-WrangleClaude 'clean', '-DryRun'
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'tasksDir'
        }
    }

    # With an origin, a worker is merged only when it is in origin/main (pushed), and the card must be Done there.
    Describe 'with an origin (merged means pushed to origin/main)' {
        BeforeEach {
            Add-Origin
            Start-FinishedClaudeWorker
            $wt = Get-ClaudeWorktree
        }
        AfterEach { Remove-Origin }

        It 'a Done card that is not pushed is kept, then removed once pushed' {
            $r = Invoke-WrangleClaude 'clean', '-DryRun'
            $r.Text | Should -Match 'skip\s+card-001.*not marked Done on origin/main'
            $r = Invoke-WrangleClaude 'done', 'CARD-001'
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'not marked Done on origin/main'
            git push -q origin main
            (Invoke-WrangleClaude 'clean', '-DryRun').Text | Should -Match 'remove card-001'
        }

        It 'a squash-merged branch is kept: its commits are not in origin/main' {
            Set-Content (Join-Path $wt 'feature.txt') 'feature'
            git -C $wt add feature.txt
            git -C $wt commit -q -m 'feature'
            Set-Content main.txt 'main advanced'
            git add main.txt
            git commit -q -m 'advance main'
            git merge -q --squash $branch
            git commit -q -m 'squash integrated'
            git push -q origin main
            $r = Invoke-WrangleClaude 'done', 'CARD-001'
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'not merged into origin/main'
            (Invoke-WrangleClaude 'clean', '-DryRun').Text | Should -Match 'skip\s+card-001.*not merged'
            Test-Path $wt | Should -BeTrue
            git branch --list $branch | Should -Not -BeNullOrEmpty
            Test-SessionTouched | Should -BeFalse
        }

        It 'a failed fetch stops done and clean and keeps the worktree' {
            git remote set-url origin (Join-Path $OrcliteTest.Root 'missing.git')
            $r = Invoke-WrangleClaude 'clean', '-DryRun'
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'could not fetch'
            (Invoke-WrangleClaude 'done', 'CARD-001').Code | Should -Not -Be 0
            Test-Path $wt | Should -BeTrue
        }
    }
}
