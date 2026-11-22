# eng/release/validate-skills.ps1 against small fake skills/ trees in TestDrive, and the real repo. Run through run-tests.ps1.
BeforeAll {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    $validate = Join-Path $repoRoot 'eng/release/validate-skills.ps1'

    # A SKILL.md; $Frontmatter replaces the whole frontmatter body when given.
    function New-Skill([string]$Root, [string]$Folder, [string]$Frontmatter) {
        $dir = New-Item -ItemType Directory (Join-Path $Root "skills/$Folder") -Force
        if (-not $PSBoundParameters.ContainsKey('Frontmatter')) {
            $Frontmatter = "name: $Folder`ndescription: Does a thing. Use when asked.`nmetadata:`n  version: `"1.2.3`""
        }
        Set-Content (Join-Path $dir 'SKILL.md') "---`n$Frontmatter`n---`n`n# Body"
    }

    function Invoke-Validate([string]$Root, [string]$Tag) {
        $a = @('-Root', $Root) + $(if ($Tag) { '-Tag', $Tag })
        $out = & pwsh -NoProfile -File $validate @a 2>&1 | Out-String
        [pscustomobject]@{ Code = $LASTEXITCODE; Text = $out }
    }
}

Describe 'validate-skills' {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Skill $root 'alpha'
        New-Skill $root 'beta'
    }

    It 'passes a valid tree' {
        $r = Invoke-Validate $root
        $r.Code | Should -Be 0
        $r.Text | Should -Match 'OK \(2 skills, version 1.2.3\)'
    }

    It 'accepts quoted name and description' {
        New-Skill $root 'alpha' "name: `"alpha`"`ndescription: 'Quoted: yes'`nmetadata:`n  version: `"1.2.3`""
        (Invoke-Validate $root).Code | Should -Be 0
    }

    It 'reports a missing SKILL.md' {
        Remove-Item (Join-Path $root 'skills/alpha/SKILL.md')
        $r = Invoke-Validate $root
        $r.Code | Should -Be 1
        $r.Text | Should -Match 'alpha: SKILL.md is missing'
    }

    It 'reports no frontmatter' {
        Set-Content (Join-Path $root 'skills/alpha/SKILL.md') "# Just a body`n"
        $r = Invoke-Validate $root
        $r.Code | Should -Be 1
        $r.Text | Should -Match 'alpha: SKILL.md has no frontmatter'
    }

    It 'reports an unclosed frontmatter' {
        Set-Content (Join-Path $root 'skills/alpha/SKILL.md') "---`nname: alpha`n"
        (Invoke-Validate $root).Text | Should -Match 'alpha: SKILL.md has no frontmatter'
    }

    It 'rejects a block scalar description: <marker>' -ForEach @(
        @{ marker = '>' }, @{ marker = '|' }, @{ marker = '>-' }, @{ marker = '|+' }
    ) {
        New-Skill $root 'alpha' "name: alpha`ndescription: $marker`n  Does a thing.`nmetadata:`n  version: `"1.2.3`""
        $r = Invoke-Validate $root
        $r.Code | Should -Be 1
        $r.Text | Should -Match "alpha: SKILL.md frontmatter: 'description' uses a block scalar"
    }

    It 'reports an empty frontmatter as missing fields, not as content' {
        Set-Content (Join-Path $root 'skills/alpha/SKILL.md') "---`n---`n`n# Body"
        $r = Invoke-Validate $root
        $r.Code | Should -Be 1
        $r.Text | Should -Match 'alpha: name is missing or empty'
        $r.Text | Should -Match 'alpha: description is missing or empty'
    }

    It 'reports a missing name' {
        New-Skill $root 'alpha' "description: d`nmetadata:`n  version: `"1.2.3`""
        $r = Invoke-Validate $root
        $r.Code | Should -Be 1
        $r.Text | Should -Match 'alpha: name is missing or empty'
    }

    It 'reports an empty name' {
        New-Skill $root 'alpha' "name:`ndescription: d`nmetadata:`n  version: `"1.2.3`""
        (Invoke-Validate $root).Text | Should -Match 'alpha: name is missing or empty'
    }

    It 'reports a name that does not match the folder' {
        New-Skill $root 'alpha' "name: other`ndescription: d`nmetadata:`n  version: `"1.2.3`""
        $r = Invoke-Validate $root
        $r.Code | Should -Be 1
        $r.Text | Should -Match "alpha: name 'other' does not match the folder"
    }

    It 'reports a name that is not kebab-case' {
        New-Skill $root 'Bad_Name' "name: Bad_Name`ndescription: d`nmetadata:`n  version: `"1.2.3`""
        $r = Invoke-Validate $root
        $r.Code | Should -Be 1
        $r.Text | Should -Match "Bad_Name: name 'Bad_Name' is not kebab-case"
    }

    It 'reports a name over 64 characters' {
        $long = 'a' * 65
        New-Skill $root $long "name: $long`ndescription: d`nmetadata:`n  version: `"1.2.3`""
        $r = Invoke-Validate $root
        $r.Code | Should -Be 1
        $r.Text | Should -Match 'name is 65 characters'
    }

    It 'reports a missing description' {
        New-Skill $root 'alpha' "name: alpha`nmetadata:`n  version: `"1.2.3`""
        $r = Invoke-Validate $root
        $r.Code | Should -Be 1
        $r.Text | Should -Match 'alpha: description is missing or empty'
    }

    It 'reports a missing version' {
        New-Skill $root 'alpha' "name: alpha`ndescription: d"
        $r = Invoke-Validate $root
        $r.Code | Should -Be 1
        $r.Text | Should -Match 'alpha: metadata.version is missing'
    }

    It 'reports a bad version format: <v>' -ForEach @(
        @{ v = 'v1.0.0' }, @{ v = '1.0' }, @{ v = '01.0.0' }
    ) {
        New-Skill $root 'alpha' "name: alpha`ndescription: d`nmetadata:`n  version: `"$v`""
        $r = Invoke-Validate $root
        $r.Code | Should -Be 1
        $r.Text | Should -Match "alpha: metadata.version '$([regex]::Escape($v))' is not X.Y.Z"
    }

    It 'reports versions that differ across skills' {
        New-Skill $root 'beta' "name: beta`ndescription: d`nmetadata:`n  version: `"1.2.4`""
        $r = Invoke-Validate $root
        $r.Code | Should -Be 1
        $r.Text | Should -Match 'versions differ'
    }

    It 'passes when -Tag matches the version' {
        $r = Invoke-Validate $root 'v1.2.3'
        $r.Code | Should -Be 0
        $r.Text | Should -Match 'tag v1.2.3'
    }

    It 'fails when -Tag does not match the version' {
        $r = Invoke-Validate $root 'v1.2.4'
        $r.Code | Should -Be 1
        $r.Text | Should -Match "tag: 'v1.2.4' does not match"
    }

    It 'fails when -Tag has a bad format: <t>' -ForEach @(
        @{ t = '1.2.3' }, @{ t = 'v1.2' }, @{ t = 'release-1' }
    ) {
        $r = Invoke-Validate $root $t
        $r.Code | Should -Be 1
        $r.Text | Should -Match 'is not of the form vX.Y.Z'
    }

    It 'reports every problem in one run' {
        Remove-Item (Join-Path $root 'skills/alpha/SKILL.md')
        New-Skill $root 'beta' "name: wrong`nmetadata:`n  version: `"x`""
        $r = Invoke-Validate $root 'nope'
        $r.Code | Should -Be 1
        $r.Text | Should -Match 'alpha: SKILL.md is missing'
        $r.Text | Should -Match "beta: name 'wrong' does not match"
        $r.Text | Should -Match 'beta: description is missing'
        $r.Text | Should -Match "beta: metadata.version 'x' is not X.Y.Z"
        $r.Text | Should -Match "tag: 'nope'"
        $r.Text | Should -Match 'FAILED \(5 problem\(s\)\)'
    }

    It 'passes on the real repo skills' {
        $r = Invoke-Validate $repoRoot
        $r.Text | Should -Match 'OK'
        $r.Code | Should -Be 0
    }
}
