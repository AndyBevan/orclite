# Multi-repo: a card in the orchestrator repo that names another repo (a 'repo:<name>' label) is built in a worktree of
# that repo, when config.json has enableMultiRepo. Run through run-tests.ps1, against the fake codex.
BeforeAll {
    . (Join-Path $PSScriptRoot 'orclite-test-helpers.ps1')
    New-OrcliteRepo
    $script:orchestrator = $OrcliteTest.Repo
    $script:orcHome = Join-Path $OrcliteTest.Root 'orclite-home'
    $script:product = Join-Path $orcHome 'repos/product-a'
    $script:cardFile = (Get-ChildItem backlog/tasks -Filter 'card-001*' | Select-Object -First 1).FullName

    # A product repo with nothing of orclite's in it.
    New-Item -ItemType Directory $product -Force | Out-Null
    git -C $product init -q -b main
    git -C $product config user.email 'test@example.com'
    git -C $product config user.name 'orclite test'
    git -C $product config commit.gpgsign false
    git -C $product config core.autocrlf false
    git -C $product commit -q --allow-empty -m init

    Set-ConfigValue 'enableMultiRepo' $true
    Set-ConfigValue 'repos' ([pscustomobject]@{ root = $orcHome })
    Set-Content .orclite/repos.json '{ "repos": { "product-a": {} } }'
    $OrcliteTest.Config = Get-Content .orclite/config.json -Raw
    Set-Hook ''

    # Gives the card the label 'repo:<name>' (or no labels), and commits the card.
    function Set-CardRepoLine([string]$Repo) {
        $lines = @(Get-Content $cardFile | Where-Object { $_ -notmatch '^labels:' -and $_ -notmatch '^\s+-\s+["'']?repo:' })
        $at = [array]::IndexOf($lines, ($lines | Where-Object { $_ -match '^dependencies:' } | Select-Object -First 1))
        $label = if ($Repo) { @('labels:', "  - repo:$Repo") } else { @('labels: []') }
        $lines = $lines[0..($at - 1)] + $label + $lines[$at..($lines.Count - 1)]
        Set-Content $cardFile $lines
        git add -A
        git commit -q -m "card repo: $Repo"
    }

    function Get-ProductWorktree { Join-Path $orcHome 'workspaces/product-a/card-001-codex' }
    function Get-ProductClaudeWorktree { Join-Path $orcHome 'workspaces/product-a/card-001' }
}

AfterAll { Remove-ScratchRepo }

Describe "multi-repo [$env:ORCLITE_FLAVOR]" {
    BeforeEach { Set-Location $orchestrator; Set-CardRepoLine 'product-a' }
    AfterEach {
        git -C $product worktree remove --force --force (Get-ProductWorktree) 2>$null
        git -C $product worktree prune
        git -C $product worktree remove --force --force (Get-ProductClaudeWorktree) 2>$null
        git -C $product worktree prune
        git -C $product branch -D card-001-codex worktree-card-001 2>$null | Out-Null
        Remove-Item (Join-Path $product '.git/wrangle-workers') -Recurse -Force -ErrorAction SilentlyContinue
        Reset-Workers
        Set-Location $orchestrator
    }

    It 'builds a card that names a catalog repo in a worktree of that repo' {
        $r = Start-CodexWorker
        $r.Code | Should -Be 0
        Test-Path (Get-ProductWorktree) | Should -BeTrue
        git -C $product rev-parse --verify -q card-001-codex | Should -Not -BeNullOrEmpty
        git rev-parse --verify -q card-001-codex | Should -BeNullOrEmpty
        Test-Path (Get-CodexWorktree) | Should -BeFalse
    }

    It 'does not need the card committed in the orchestrator' {
        Add-Content $cardFile "`nedited, not committed"
        (Start-CodexWorker).Code | Should -Be 0
        git reset -q --hard
    }

    It 'tells the worker to update the card in the orchestrator checkout' {
        $r = Invoke-Wrangle 'start', 'CARD-001', '-DryRun'
        $r.Code | Should -Be 0
        $r.Text | Should -Match 'lives in the orchestrator repo at'
        $r.Text | Should -Match ([regex]::Escape((Split-Path $cardFile -Leaf)))
    }

    It 'gives a multi-repo card the full-auto workflow too: close the card in the orchestrator, then merge' {
        Set-ConfigValue 'workflowMode' 'FULL_AUTO_LOCAL'
        $r = Invoke-Wrangle 'start', 'CARD-001', '-DryRun'
        $r.Code | Should -Be 0
        $r.Text | Should -Match 'lives in the orchestrator repo at'
        $r.Text | Should -Match 'Close the card'
        $r.Text | Should -Match 'merge into `main`'
    }

    It 'gives a single-repo card the card-in-your-worktree text, with any workflow' {
        Set-CardRepoLine ''
        Set-ConfigValue 'workflowMode' 'NOREPORT'
        $r = Invoke-Wrangle 'start', 'CARD-001', '-DryRun'
        $r.Code | Should -Be 0
        $r.Text | Should -Match 'in your worktree'
        $r.Text | Should -Not -Match 'orchestrator repo at'
        $r.Text | Should -Match 'Send no message when you finish'
    }

    It 'uses the card repo for a card with owner/name when it is cloned in repos/' {
        Set-CardRepoLine 'AndyBevan/product-a'
        (Start-CodexWorker).Code | Should -Be 0
        Test-Path (Get-ProductWorktree) | Should -BeTrue
    }

    It 'builds a Claude worker in the product repo too' {
        $r = Start-ClaudeWorker
        $r.Code | Should -Be 0
        Test-Path (Get-ProductClaudeWorktree) | Should -BeTrue
        git -C $product rev-parse --verify -q worktree-card-001 | Should -Not -BeNullOrEmpty
        Test-Path (Get-ClaudeWorktree) | Should -BeFalse
    }

    It "tells the worker the repo's own conventions file when repos.json sets one" {
        $catalog = Get-Content .orclite/repos.json -Raw
        Set-Content .orclite/repos.json '{ "repos": { "product-a": { "conventionsFile": "PRODUCT-CONVENTIONS.md" } } }'
        try {
            $r = Invoke-Wrangle 'start', 'CARD-001', '-DryRun'
            $r.Code | Should -Be 0
            $r.Text | Should -Match 'PRODUCT-CONVENTIONS\.md'
        }
        finally { Set-Content .orclite/repos.json $catalog -NoNewline }
    }

    It 'rejects .. as a repo name' {
        Set-CardRepoLine 'AndyBevan/..'
        $r = Start-CodexWorker
        $r.Code | Should -Not -Be 0
        $r.Text | Should -Match 'not a repo name'
    }

    It 'fails for a name that is not in repos.json' {
        Set-CardRepoLine 'nope'
        $r = Start-CodexWorker
        $r.Code | Should -Not -Be 0
        $r.Text | Should -Match "repo 'nope' is not in"
    }

    It 'fails for owner/name with no local clone' {
        Set-CardRepoLine 'AndyBevan/not-cloned'
        $r = Start-CodexWorker
        $r.Code | Should -Not -Be 0
        $r.Text | Should -Match 'is not cloned at'
    }

    It 'builds in a repo that has no .orclite folder' {
        Test-Path (Join-Path $product '.orclite') | Should -BeFalse
        (Start-CodexWorker).Code | Should -Be 0
        Test-Path (Get-ProductWorktree) | Should -BeTrue
    }

    It "runs the repo's own post-worktree-create hook in the new worktree" {
        New-Item -ItemType Directory (Join-Path $product '.orclite/hooks') -Force | Out-Null
        # The same line writes the file in pwsh and in bash.
        Set-Content (Join-Path $product ".orclite/hooks/post-worktree-create.$OrcliteFlavor") "echo ran > hook-ran.txt`n" -NoNewline
        try {
            (Start-CodexWorker).Code | Should -Be 0
            Test-Path (Join-Path (Get-ProductWorktree) 'hook-ran.txt') | Should -BeTrue
        }
        finally { Remove-Item (Join-Path $product '.orclite') -Recurse -Force }
    }

    It 'a card with no repo line builds in the orchestrator, as before' {
        Set-CardRepoLine ''
        (Start-CodexWorker).Code | Should -Be 0
        Test-Path (Get-CodexWorktree) | Should -BeTrue
        Test-Path (Get-ProductWorktree) | Should -BeFalse
    }

    It 'ignores the repo line when enableMultiRepo is off' {
        Set-ConfigValue 'enableMultiRepo' $false
        (Start-CodexWorker).Code | Should -Be 0
        Test-Path (Get-CodexWorktree) | Should -BeTrue
    }

    Describe 'done and clean' {
        It 'done refuses while the card is not Done in the orchestrator' {
            Start-CodexWorker | Out-Null
            $r = Invoke-Wrangle 'done', 'CARD-001'
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'not marked Done'
            Test-Path (Get-ProductWorktree) | Should -BeTrue
        }

        It 'clean skips a card that is not Done' {
            Start-CodexWorker | Out-Null
            $r = Invoke-Wrangle 'clean', '-DryRun'
            $r.Code | Should -Be 0
            $r.Text | Should -Match 'skip\s+card-001.*not marked Done'
        }

        It 'done removes the worktree once the card is Done and the branch is merged in the product repo' {
            Start-CodexWorker | Out-Null
            Set-CardDone
            try {
                $r = Invoke-Wrangle 'done', 'CARD-001'
                $r.Code | Should -Be 0
                Test-Path (Get-ProductWorktree) | Should -BeFalse
                git -C $product rev-parse --verify -q card-001-codex | Should -BeNullOrEmpty
            }
            finally { Undo-CardDone }
        }

        It 'clean removes a Done, merged worker in the product repo' {
            Start-CodexWorker | Out-Null
            Set-CardDone
            try {
                $r = Invoke-Wrangle 'clean'
                $r.Code | Should -Be 0
                $r.Text | Should -Match 'remove card-001'
                Test-Path (Get-ProductWorktree) | Should -BeFalse
                git -C $product rev-parse --verify -q card-001-codex | Should -BeNullOrEmpty
            }
            finally { Undo-CardDone }
        }

        It 'done refuses while the branch is not merged in the product repo' {
            Start-CodexWorker | Out-Null
            git -C (Get-ProductWorktree) commit -q --allow-empty -m 'work'
            Set-CardDone
            try {
                $r = Invoke-Wrangle 'done', 'CARD-001'
                $r.Code | Should -Not -Be 0
                $r.Text | Should -Match 'not merged'
            }
            finally { Undo-CardDone }
        }
    }
}
