# Install orclite into a scratch repo, then check the prompt the launchers build (start -DryRun) and the pre-push stub.
# Needs git and the `backlog` CLI on PATH. Run through run-tests.ps1, for either flavor of the scripts (ORCLITE_FLAVOR).
BeforeAll {
    . (Join-Path $PSScriptRoot 'orclite-test-helpers.ps1')
    $unfilled = '<(task-id|task-file|doc|code-review|report-to|main-branch|conventions-file|setup-steps)[>:]'
    New-ScratchRepo
    $installed = Install-Orclite
    New-TestCard
    Set-ConfigValue 'agent' 'codex'
    $OrcliteTest.Config = Get-Content .orclite/config.json -Raw
}

AfterAll { Remove-ScratchRepo }

Describe "install and prompts [$env:ORCLITE_FLAVOR]" {
    AfterEach { Reset-Config }

    Describe 'install and card creation' {
        It 'setup-repo succeeds' { $installed | Should -BeTrue }
        It 'creates backlog/config.yml' { Test-Path 'backlog/config.yml' | Should -BeTrue }
        It 'card-new creates CARD-001' { (Get-ChildItem backlog/tasks -Filter 'card-001*').Count | Should -Be 1 }
    }

    Describe 'flavor' {
        BeforeAll { $other = if ($OrcliteFlavor -eq 'sh') { 'ps1' } else { 'sh' } }

        It 'the skills carry the scripts of both flavors' {
            foreach ($ext in 'ps1', 'sh') {
                Test-Path ".claude/skills/card-wrangler/scripts/wrangle.$ext" | Should -BeTrue -Because $ext
                Test-Path ".claude/skills/card-new/card-new.$ext" | Should -BeTrue -Because $ext
            }
        }
        It 'setup puts only the hooks of the chosen flavor in .orclite/hooks' {
            Get-ChildItem .orclite/hooks -File | Where-Object { $_.Name -match "\.$other$" } | Should -BeNullOrEmpty
        }
        It 'installs the scripts of the chosen flavor' {
            Test-Path ".claude/skills/card-wrangler/scripts/wrangle.$OrcliteFlavor" | Should -BeTrue
            Test-Path ".claude/skills/card-new/card-new.$OrcliteFlavor" | Should -BeTrue
            Test-Path ".orclite/hooks/post-worktree-create.$OrcliteFlavor" | Should -BeTrue
        }
        It 'the docs show the commands of both flavors, so the same files work for either' {
            $skill = Get-Content .claude/skills/card-wrangler/SKILL.md -Raw
            $skill | Should -Match 'wrangle\.ps1'
            $skill | Should -Match 'wrangle\.sh'
            (Get-Content .claude/skills/card-new/SKILL.md -Raw) | Should -Match 'card-new\.sh'
        }
        It 'the sh scripts are executable' -Skip:($OrcliteFlavor -ne 'sh' -or $IsWindows) {
            foreach ($f in Get-ChildItem .claude, .orclite -Recurse -File -Filter *.sh) { (bash -c "test -x '$($f.FullName)' && echo yes") | Should -Be 'yes' -Because $f.Name }
        }
    }

    Describe 'start -DryRun' {
        It 'builds a complete prompt for <agent>' -ForEach @(@{ Agent = 'claude' }, @{ Agent = 'codex' }) {
            Set-ConfigValue 'agent' $Agent
            $r = if ($Agent -eq 'claude') { Invoke-WrangleClaude 'start', 'CARD-001', '-Orchestrator', 'test-orchestrator', '-DryRun' }
                 else { Invoke-Wrangle 'start', 'CARD-001', '-DryRun' }
            $r.Code | Should -Be 0 -Because $r.Text
            $r.Text | Should -Match 'Build CARD-001'
            $r.Text | Should -Not -Match $unfilled
        }

        It 'appends KICKOFF_CUSTOM.md when the repo has one' {
            $custom = Join-Path $OrcliteTest.Repo '.orclite/KICKOFF_CUSTOM.md'
            [IO.File]::WriteAllText($custom, "`nCUSTOM-MARKER`n")
            try { $r = Invoke-Wrangle 'start', 'CARD-001', '-DryRun' }
            finally { Remove-Item $custom }
            $r.Text | Should -Match 'CUSTOM-MARKER'
        }

        It 'workflowMode <Mode> picks the end of the prompt' -ForEach @(
            @{ Mode = 'MINIMAL'; Expected = 'NEEDS-INPUT' }
            @{ Mode = 'FULL_AUTO_LOCAL'; Expected = 'pre-push-check\.(ps1|sh)' }
            @{ Mode = 'NOREPORT'; Expected = 'Send no message' }
        ) {
            Set-ConfigValue 'workflowMode' $Mode
            $r = Invoke-Wrangle 'start', 'CARD-001', '-DryRun'
            $r.Code | Should -Be 0
            $r.Text | Should -Not -Match $unfilled
            $r.Text | Should -Match $Expected
            $r.Text | Should -Match 'Build CARD-001'
        }

        It 'a missing kickoff file fails the start and names the file' {
            $file = Join-Path $OrcliteTest.Repo '.claude/skills/card-wrangler/kickoff/KICKOFF.md'
            $saved = Get-Content $file -Raw
            Remove-Item $file
            try { $r = Invoke-Wrangle 'start', 'CARD-001', '-DryRun' }
            finally { [IO.File]::WriteAllText($file, $saved) }
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'KICKOFF\.md'
        }

        It 'an unknown workflowMode fails and names it' {
            Set-ConfigValue 'workflowMode' 'NOSUCHMODE'
            $r = Invoke-Wrangle 'start', 'CARD-001', '-DryRun'
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'NOSUCHMODE'
        }
    }

    Describe 'pre-push-check stub' {
        It 'fails with a stub message until the repo fills it in' {
            $r = Invoke-Script .orclite/hooks/pre-push-check.ps1
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'is a stub'
        }
    }
}
