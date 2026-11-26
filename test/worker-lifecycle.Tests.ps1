# The worker verbs (start, logs, stop, resume, clean, done) for Codex and Claude, against the fake agents. Run through
# run-tests.ps1. The refusal paths of clean and done (dirty, unmerged, running, not pushed) are in worker-safety.Tests.ps1.
# A Describe with BeforeAll/AfterAll is one sequence: its tests share the worker and run in order.
# The tests that hold a file open so the worktree cannot be removed need Windows, which refuses to delete an open file.
BeforeDiscovery {
    $canLock = [bool]$IsWindows
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'orclite-test-helpers.ps1')
    New-OrcliteRepo
}

AfterAll { Remove-ScratchRepo }

Describe "worker lifecycle [$env:ORCLITE_FLAVOR]" {
    BeforeEach { Set-Location $OrcliteTest.Repo }

    Describe 'clean and done leave a worker whose card is not Done' {
        BeforeAll { $notDone = 'skip\s+card-001.*not marked Done' }
        BeforeEach { Set-Hook '' }
        AfterEach { Reset-Workers }

        It 'codex clean skips it' {
            Start-CodexWorker | Out-Null
            $r = Invoke-Wrangle 'clean', '-DryRun'
            $r.Code | Should -Be 0
            $r.Text | Should -Match $notDone
        }

        It 'codex done refuses and keeps the worktree' {
            Start-CodexWorker | Out-Null
            $r = Invoke-Wrangle 'done', 'CARD-001'
            $r.Code | Should -Not -Be 0
            Test-Path (Get-CodexWorktree) | Should -BeTrue
        }

        It 'claude clean skips it' {
            Start-ClaudeWorker | Out-Null
            $r = Invoke-WrangleClaude 'clean', '-DryRun'
            $r.Code | Should -Be 0
            $r.Text | Should -Match $notDone
        }
    }

    Describe 'Codex worker: start twice, logs, stop, resume, done' {
        BeforeAll { Set-Hook ''; Start-CodexWorker | Out-Null }
        AfterAll { Undo-CardDone; Reset-Workers }

        It 'a second start is refused' {
            $r = Start-CodexWorker
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'already exists'
        }

        It 'logs works' { (Invoke-Wrangle 'logs', 'CARD-001').Code | Should -Be 0 }

        It 'stop says the worker is not running' {
            $r = Invoke-Wrangle 'stop', 'CARD-001'
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'not running'
        }

        It 'resume -DryRun works' {
            $r = Invoke-Wrangle 'resume', 'CARD-001', '-DryRun'
            $r.Code | Should -Be 0
            $r.Text | Should -Match 'resume'
        }

        It 'done removes the worktree, the branch and the worker state' {
            Set-CardDone
            $r = Invoke-Wrangle 'done', 'CARD-001'
            $r.Code | Should -Be 0 -Because $r.Text
            Test-Path (Get-CodexWorktree) | Should -BeFalse
            git branch --list card-001-codex | Should -BeNullOrEmpty
            Test-Path (Join-Path (git rev-parse --git-common-dir) 'wrangle-workers/card-001') | Should -BeFalse
        }
    }

    Describe 'Claude worker: resume, stop, logs, done, with a fake session' {
        BeforeAll { Set-Hook ''; Start-ClaudeWorker | Out-Null; $env:FAKE_SESSION = 'card-001' }
        AfterAll { Undo-CardDone; Reset-Workers; Clear-FakeEnv }

        It 'resume -DryRun works' {
            $r = Invoke-WrangleClaude 'resume', 'CARD-001', '-DryRun'
            $r.Code | Should -Be 0
            $r.Text | Should -Match 'resume'
        }

        It 'stop runs claude stop' {
            $r = Invoke-WrangleClaude 'stop', 'CARD-001'
            $r.Code | Should -Be 0
            $r.Text | Should -Match 'claude stop'
        }

        It 'logs runs claude logs' {
            $r = Invoke-WrangleClaude 'logs', 'CARD-001'
            $r.Code | Should -Be 0
            $r.Text | Should -Match 'claude logs'
        }

        It 'done refuses while the card is not Done' {
            $r = Invoke-WrangleClaude 'done', 'CARD-001'
            $r.Code | Should -Not -Be 0
            Test-Path (Get-ClaudeWorktree) | Should -BeTrue
        }

        It 'done removes the worktree and the branch' {
            Set-CardDone
            $r = Invoke-WrangleClaude 'done', 'CARD-001'
            $r.Code | Should -Be 0 -Because $r.Text
            Test-Path (Get-ClaudeWorktree) | Should -BeFalse
            git branch --list worktree-card-001 | Should -BeNullOrEmpty
        }
    }

    Describe 'clean removes a finished worker, for each agent' {
        BeforeAll { Set-Hook ''; Start-CodexWorker | Out-Null; Start-ClaudeWorker | Out-Null; Set-CardDone }
        AfterAll { Undo-CardDone; Reset-Workers }

        It 'codex clean removes the worktree and branch' {
            $r = Invoke-Wrangle 'clean'
            $r.Code | Should -Be 0
            Test-Path (Get-CodexWorktree) | Should -BeFalse
            git branch --list card-001-codex | Should -BeNullOrEmpty
        }

        It 'claude clean removes the worktree and branch' {
            $r = Invoke-WrangleClaude 'clean'
            $r.Code | Should -Be 0
            Test-Path (Get-ClaudeWorktree) | Should -BeFalse
            git branch --list worktree-card-001 | Should -BeNullOrEmpty
        }
    }

    Describe 'clean and done keep a worktree that is not clean, not merged, or cannot be removed' {
        BeforeAll { Set-Hook ''; Start-CodexWorker | Out-Null; Set-CardDone; $wt = Get-CodexWorktree }
        AfterAll { Undo-CardDone; Reset-Workers }

        It 'clean skips a worktree with an untracked file, and done refuses it' {
            Set-Content (Join-Path $wt 'scratch.txt') 'x'
            try {
                (Invoke-Wrangle 'clean', '-DryRun').Text | Should -Match 'skip\s+card-001.*uncommitted'
                $r = Invoke-Wrangle 'done', 'CARD-001'
                $r.Code | Should -Not -Be 0
                Test-Path $wt | Should -BeTrue
            }
            finally { Remove-Item (Join-Path $wt 'scratch.txt') -ErrorAction SilentlyContinue }
        }

        It 'clean skips a worktree whose HEAD is not merged' {
            git -C $wt checkout -q --detach
            git -C $wt commit -q --allow-empty -m 'detached work'
            try { (Invoke-Wrangle 'clean', '-DryRun').Text | Should -Match 'skip\s+card-001.*HEAD is not merged' }
            finally { git -C $wt checkout -q card-001-codex }
        }

        # Last: it leaves a half-deleted worktree.
        It 'clean keeps the branch when the worktree cannot be removed' -Skip:(-not $canLock) {
            $lock = [IO.File]::Open((Join-Path $wt '.claude/skills/card-wrangler/kickoff/KICKOFF.md'), 'Open', 'Read', 'None')
            try { $r = Invoke-Wrangle 'clean' }
            finally { $lock.Dispose() }
            Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue
            git worktree prune
            $r.Text | Should -Match 'could not be removed'
            git branch --list card-001-codex | Should -Not -BeNullOrEmpty
        }
    }

    # The fake claude logs every call to $env:FAKE_CLAUDE_LOG, so a test can see what the launcher asked it to do.
    Describe 'Claude worker: model label, resume dry run, removal that fails keeps the session, a failing claude' {
        BeforeAll {
            Set-Hook ''
            $env:FAKE_CLAUDE_LOG = Join-Path $OrcliteTest.Root 'claude.log'
            backlog task edit CARD-001 -l model-opus | Out-Null
            git add -A
            git commit -q -m 'model label'
        }
        AfterAll { Undo-CardDone; Reset-Workers; Clear-FakeEnv }

        It 'start with an unrecognised model label fails and leaves no worktree or branch behind' {
            backlog task edit CARD-001 -l model-opsu | Out-Null
            git add -A
            git commit -q -m 'bad model label'
            try { $r = Start-ClaudeWorker }
            finally {
                backlog task edit CARD-001 -l model-opus | Out-Null
                git add -A
                git commit -q -m 'model label'
            }
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'not recognised'
            Test-Path (Get-ClaudeWorktree) | Should -BeFalse
            git branch --list worktree-card-001 | Should -BeNullOrEmpty
        }

        It 'start passes the model from the label' {
            $r = Start-ClaudeWorker
            $r.Code | Should -Be 0 -Because $r.Text
            Get-ClaudeLog | Should -Match '--model opus'
        }

        It 'resume -DryRun names the worktree and does not call claude --resume' {
            $env:FAKE_SESSION = 'card-001'
            Remove-Item $env:FAKE_CLAUDE_LOG
            $r = Invoke-WrangleClaude 'resume', 'CARD-001', '-DryRun'
            $r.Code | Should -Be 0
            $r.Text | Should -Match ([regex]::Escape((Get-ClaudeWorktree)))
            Get-ClaudeLog | Should -Not -Match '--resume'
        }

        # Flaky now and then (seen once in a full run, passing alone and on rerun: git reported 'uncommitted changes' instead of the
        # failed removal). It holds a file open on Windows, and Windows file locking and deletion depend on timing: a virus scanner or
        # indexer touching the worktree can change the outcome. Rerun before assuming a real failure.
        It 'clean keeps the branch and the session when the worktree cannot be removed' -Skip:(-not $canLock) {
            Set-CardDone
            $wt = Get-ClaudeWorktree
            git -C $wt status --short | Out-Null   # refresh its index first: git cannot hash a locked file it has not checked yet
            $lock = [IO.File]::Open((Join-Path $wt '.claude/skills/card-wrangler/kickoff/KICKOFF.md'), 'Open', 'Read', 'None')
            try { $r = Invoke-WrangleClaude 'clean' }
            finally { $lock.Dispose() }
            $r.Text | Should -Match 'could not be removed' -Because ($r.Text + (Get-ClaudeLog))
            git branch --list worktree-card-001 | Should -Not -BeNullOrEmpty
            Get-ClaudeLog | Should -Not -Match '(?m)^rm\s'
        }

        # The failed removal left a half-deleted worktree; clear it, then a fresh worker shows the log does record `rm`.
        It 'clean removes the session when the worktree is removed' {
            Set-CardDone
            Remove-Item (Get-ClaudeWorktree) -Recurse -Force -ErrorAction SilentlyContinue
            git worktree prune
            Reset-Workers
            Remove-Item Env:FAKE_SESSION   # with it set, a start is refused: the session already exists
            Start-ClaudeWorker | Out-Null
            $env:FAKE_SESSION = 'card-001'
            Remove-Item $env:FAKE_CLAUDE_LOG
            $r = Invoke-WrangleClaude 'clean'
            $r.Code | Should -Be 0 -Because $r.Text
            Get-ClaudeLog | Should -Match '(?m)^rm\s'
            # the idle session is stopped before the worktree goes, so it cannot hold the folder open
            Get-ClaudeLog | Should -Match '(?ms)^stop\s.*^rm\s'
        }

        It 'clean says so when the worktree folder is a leftover that git no longer knows' {
            Reset-Workers
            Remove-Item Env:FAKE_SESSION -ErrorAction SilentlyContinue
            Start-ClaudeWorker | Out-Null
            $wt = Get-ClaudeWorktree
            git worktree remove --force --force $wt
            New-Item -ItemType Directory $wt -Force | Out-Null
            $r = Invoke-WrangleClaude 'clean'
            $r.Text | Should -Match 'leftover folder'
            Test-Path $wt | Should -BeTrue
            Remove-Item $wt -Recurse -Force
            git worktree prune
            Reset-Workers
        }

        It 'start fails and makes no worktree when claude agents fails' {
            Reset-Workers
            Remove-Item Env:FAKE_SESSION -ErrorAction SilentlyContinue
            $env:FAKE_AGENTS_FAIL = '1'
            try { $r = Start-ClaudeWorker } finally { Remove-Item Env:FAKE_AGENTS_FAIL }
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'claude agents'
            Test-Path (Get-ClaudeWorktree) | Should -BeFalse
        }

        It 'start without --orchestrator says claude agents failed, not that it is outside a session' {
            Reset-Workers
            Remove-Item Env:FAKE_SESSION -ErrorAction SilentlyContinue
            $env:FAKE_AGENTS_FAIL = '1'
            try { $r = Invoke-WrangleClaude 'start', 'CARD-001' } finally { Remove-Item Env:FAKE_AGENTS_FAIL }
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'claude agents'
            Test-Path (Get-ClaudeWorktree) | Should -BeFalse
        }

        It 'a failing claude fails the start and its output is shown' {
            Reset-Workers
            Remove-Item Env:FAKE_SESSION -ErrorAction SilentlyContinue
            $env:FAKE_CLAUDE_FAIL = '1'
            $r = Start-ClaudeWorker
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'simulated native failure'
        }
    }
}
