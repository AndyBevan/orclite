# card-new (its options and quoting) and setup-repo (re-running, project name, bad arguments), for either flavor of the
# scripts. Needs git and the `backlog` CLI on PATH. Run through run-tests.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'orclite-test-helpers.ps1')
    New-ScratchRepo
    if (-not (Install-Orclite)) { throw 'install failed' }
    $cardNew = ".claude/skills/card-new/card-new.ps1"
    function New-Card([string[]]$CardArgs) { Invoke-Script $cardNew $CardArgs }
    function Get-CardText([string]$Title) {
        $f = Get-ChildItem backlog -Recurse -Filter '*.md' | Where-Object { (Get-Content $_.FullName -Raw) -match [regex]::Escape($Title) } | Select-Object -First 1
        if ($f) { Get-Content $f.FullName -Raw }
    }
    # Runs setup-repo (from orclite's skills/, or from $Skills) on a folder. Returns its exit code and what it printed.
    function Invoke-SetupRepo([string]$Target, [string[]]$SetupArgs = @(), [string]$Skills = (Join-Path $OrcliteRoot 'skills')) {
        $out = if ($OrcliteFlavor -eq 'sh') { & bash (Join-Path $Skills 'card-wrangler/scripts/setup-repo.sh') --target $Target @SetupArgs 2>&1 | Out-String }
               else { & pwsh -NoProfile -File (Join-Path $Skills 'card-wrangler/scripts/setup-repo.ps1') -Target $Target @SetupArgs 2>&1 | Out-String }
        [pscustomobject]@{ Code = $LASTEXITCODE; Text = $out }
    }
    # Runs setup-repo on a new git repo and returns the folder, the exit code and what it printed.
    function Install-Into([string[]]$SetupArgs) {
        $dir = Join-Path $OrcliteTest.Root "install-$([guid]::NewGuid().ToString('N').Substring(0, 6))"
        New-Item -ItemType Directory $dir | Out-Null
        git -C $dir init -q -b main
        $r = Invoke-SetupRepo $dir $SetupArgs
        [pscustomobject]@{ Dir = $dir; Code = $r.Code; Text = $r.Text }
    }
}

AfterAll { Remove-ScratchRepo }

Describe "card-new [$env:ORCLITE_FLAVOR]" {
    It 'keeps quotes, backticks, dollar signs and several lines in the description' {
        $d = "Intent: it's `"quoted`"`n`n``code`` and `$HOME`n- item"
        $r = New-Card '-Title', 'Quoting card', '-Description', $d, '-Ac', 'one'
        $r.Code | Should -Be 0 -Because $r.Text
        $text = Get-CardText 'Quoting card'
        $text | Should -Match 'it''s "quoted"'
        $text | Should -Match '`code` and \$HOME'
        $text | Should -Match '- item'
    }

    It 'adds each acceptance criterion' {
        # PowerShell takes a list for a repeated option; the sh script takes the option again.
        $acs = if ($OrcliteFlavor -eq 'sh') { @('--ac', 'first criterion', '--ac', 'second criterion') } else { @('-Ac', 'first criterion,second criterion') }
        $r = New-Card (@('-Title', 'Ac card', '-Description', 'Intent: x.') + $acs)
        $r.Code | Should -Be 0 -Because $r.Text
        $text = Get-CardText 'Ac card'
        $text | Should -Match 'first criterion'
        $text | Should -Match 'second criterion'
    }

    It 'labels the card with its model and records its dependency' {
        $r = New-Card '-Title', 'Model card', '-Description', 'Intent: x.', '-Model', 'haiku', '-Dep', 'CARD-001'
        $r.Code | Should -Be 0 -Because $r.Text
        $text = Get-CardText 'Model card'
        $text | Should -Match 'model-haiku'
        $text | Should -Match '(?i)card-001'
    }

    It 'a draft goes to backlog/drafts' {
        $r = New-Card '-Title', 'Draft card', '-Description', 'Intent: x.', '-Draft'
        $r.Code | Should -Be 0 -Because $r.Text
        (Get-ChildItem backlog/drafts -Filter '*.md' | Where-Object { $_.Name -match 'Draft' }) | Should -Not -BeNullOrEmpty
    }

    It 'without a description uses the template' {
        $r = New-Card '-Title', 'Template card'
        $r.Code | Should -Be 0 -Because $r.Text
        Get-CardText 'Template card' | Should -Match 'Why this work is wanted'
    }

    # PowerShell prompts for a missing mandatory parameter, which would wait for a person here.
    It 'fails without a title' -Skip:($OrcliteFlavor -ne 'sh') {
        (New-Card '-Description', 'x').Code | Should -Not -Be 0
    }

    It 'fails on an unknown option' {
        (New-Card '-Title', 'x', '-Nonsense', 'y').Code | Should -Not -Be 0
    }

    It 'fails, naming the file, when the template is missing and no description is given' {
        $file = '.claude/skills/card-new/card-template.md'
        $saved = Get-Content $file -Raw
        Remove-Item $file
        try { $r = New-Card '-Title', 'No template card' }
        finally { [IO.File]::WriteAllText((Join-Path $OrcliteTest.Repo $file), $saved) }
        $r.Code | Should -Not -Be 0
        $r.Text | Should -Match 'card-template\.md'
        Get-CardText 'No template card' | Should -BeNullOrEmpty
    }
}

Describe "setup-repo [$env:ORCLITE_FLAVOR]" {
    It 'a second run changes nothing and says so' {
        $first = Install-Into @()
        $first.Code | Should -Be 0 -Because $first.Text
        $second = (Invoke-SetupRepo $first.Dir).Text
        $second | Should -Not -Match 'added'
        $second | Should -Match 'skip'
    }

    It 'leaves no Backlog.md instructions for agents' {
        $r = Install-Into @()
        $r.Code | Should -Be 0 -Because $r.Text
        Join-Path $r.Dir 'AGENTS.md' | Should -Not -Exist
        Join-Path $r.Dir 'CLAUDE.md' | Should -Not -Exist
    }

    It 'puts the project name in backlog/config.yml' {
        $r = Install-Into @($(if ($OrcliteFlavor -eq 'sh') { '--project-name' } else { '-ProjectName' }), 'Zebra Project')
        $r.Code | Should -Be 0 -Because $r.Text
        Get-Content (Join-Path $r.Dir 'backlog/config.yml') -Raw | Should -Match 'Zebra Project'
    }

    It 'rejects an unknown flavor' {
        (Install-Into @($(if ($OrcliteFlavor -eq 'sh') { '--flavor' } else { '-Flavor' }), 'nonsense')).Code | Should -Not -Be 0
    }

    It 'rejects a folder that does not exist' {
        (Invoke-SetupRepo (Join-Path $OrcliteTest.Root 'nothing-here')).Code | Should -Not -Be 0
    }

    It 'puts the hooks of the other flavor in .orclite/hooks on request' {
        $other = if ($OrcliteFlavor -eq 'sh') { 'ps1' } else { 'sh' }
        $r = Install-Into @($(if ($OrcliteFlavor -eq 'sh') { '--flavor' } else { '-Flavor' }), $other)
        $r.Code | Should -Be 0 -Because $r.Text
        Test-Path (Join-Path $r.Dir ".orclite/hooks/post-worktree-create.$other") | Should -BeTrue
        Test-Path (Join-Path $r.Dir ".orclite/hooks/post-worktree-create.$OrcliteFlavor") | Should -BeFalse
    }

    It 'fails when backlog-config.yml is missing from the templates' -Skip:($OrcliteFlavor -ne 'sh') {
        $copy = Join-Path $OrcliteTest.Root 'skills-copy'
        Copy-Item (Join-Path $OrcliteRoot 'skills') $copy -Recurse
        Remove-Item (Join-Path $copy 'card-wrangler/templates/backlog-config.yml')
        $dir = Join-Path $OrcliteTest.Root 'install-nocfg'
        New-Item -ItemType Directory $dir | Out-Null
        git -C $dir init -q -b main
        $r = Invoke-SetupRepo $dir @() $copy
        $r.Code | Should -Not -Be 0
        $r.Text | Should -Match 'backlog-config\.yml'
    }
}
