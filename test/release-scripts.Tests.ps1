# eng/release/bump.ps1 and tag.ps1 against a small fake repo in TestDrive. Run through run-tests.ps1.
BeforeAll {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    $bump = Join-Path $repoRoot 'eng/release/bump.ps1'
    $tag = Join-Path $repoRoot 'eng/release/tag.ps1'

    # A git repo with two valid skills at 1.0.0, committed.
    function New-FakeRepo([string]$Path) {
        foreach ($s in 'alpha', 'beta') {
            $dir = New-Item -ItemType Directory (Join-Path $Path "skills/$s") -Force
            # WriteAllText, not Set-Content: Set-Content ends the file with CRLF on Windows.
            [IO.File]::WriteAllText((Join-Path $dir 'SKILL.md'), "---`nname: $s`ndescription: Does a thing.`nmetadata:`n  version: `"1.0.0`"`n---`n`n# Body`n")
        }
        git -C $Path init -q -b main
        git -C $Path config user.email 'test@example.com'
        git -C $Path config user.name 'Test'
        git -C $Path config core.autocrlf false
        git -C $Path add -A
        git -C $Path commit -q -m 'start'
    }

    function Invoke-Script([string]$Script, [string[]]$Arguments) {
        $out = & pwsh -NoProfile -File $Script @Arguments 2>&1 | Out-String
        [pscustomobject]@{ Code = $LASTEXITCODE; Text = $out }
    }
}

Describe 'bump.ps1' {
    BeforeEach {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-FakeRepo $repo
    }

    It 'sets the version in every skill and commits it' {
        $r = Invoke-Script $bump @('-Version', '1.1.0', '-Root', $repo)
        $r.Code | Should -Be 0
        foreach ($s in 'alpha', 'beta') { Get-Content (Join-Path $repo "skills/$s/SKILL.md") -Raw | Should -Match 'version: "1.1.0"' }
        git -C $repo log -1 --format=%s | Should -Be 'Release v1.1.0'
        git -C $repo status --porcelain | Should -BeNullOrEmpty
    }

    It 'fails when the commit fails' {
        # Signing with a program that always fails makes `git commit` fail on every OS.
        git -C $repo config commit.gpgsign true
        git -C $repo config gpg.program false
        $r = Invoke-Script $bump @('-Version', '1.1.0', '-Root', $repo)
        $r.Code | Should -Not -Be 0
        $r.Text | Should -Not -Match 'Committed'
    }

    It 'does nothing, successfully, when every skill is already at the version' {
        $r = Invoke-Script $bump @('-Version', '1.0.0', '-Root', $repo)
        $r.Code | Should -Be 0
        $r.Text | Should -Match 'already at 1.0.0'
        git -C $repo log -1 --format=%s | Should -Be 'start'
    }

    It 'changes nothing with -DryRun' {
        $r = Invoke-Script $bump @('-Version', '1.1.0', '-Root', $repo, '-DryRun')
        $r.Code | Should -Be 0
        $r.Text | Should -Match 'alpha: 1.0.0 -> 1.1.0'
        git -C $repo status --porcelain | Should -BeNullOrEmpty
        git -C $repo log -1 --format=%s | Should -Be 'start'
    }

    It 'refuses a dirty working tree' {
        Add-Content (Join-Path $repo 'skills/alpha/SKILL.md') 'edit'
        $r = Invoke-Script $bump @('-Version', '1.1.0', '-Root', $repo)
        $r.Code | Should -Not -Be 0
        $r.Text | Should -Match 'not clean'
    }

    It 'refuses a version that is not X.Y.Z' {
        $r = Invoke-Script $bump @('-Version', 'v1.1', '-Root', $repo)
        $r.Code | Should -Not -Be 0
        $r.Text | Should -Match 'is not X.Y.Z'
    }

    It 'undoes the change when validation fails' {
        # beta has no description, so validate-skills fails after the bump.
        Set-Content (Join-Path $repo 'skills/beta/SKILL.md') "---`nname: beta`nmetadata:`n  version: `"1.0.0`"`n---`n"
        git -C $repo commit -q -am 'break beta'
        $r = Invoke-Script $bump @('-Version', '1.1.0', '-Root', $repo)
        $r.Code | Should -Not -Be 0
        Get-Content (Join-Path $repo 'skills/alpha/SKILL.md') -Raw | Should -Match 'version: "1.0.0"'
        git -C $repo status --porcelain | Should -BeNullOrEmpty
        git -C $repo log -1 --format=%s | Should -Be 'break beta'
    }
}

Describe 'validate-line-endings.ps1' {
    BeforeAll { $validateEol = Join-Path $repoRoot 'eng/release/validate-line-endings.ps1' }
    BeforeEach {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-FakeRepo $repo
    }

    It 'passes when every file is LF' {
        (Invoke-Script $validateEol @('-Root', $repo)).Code | Should -Be 0
    }

    It 'fails and names a committed CRLF file' {
        [IO.File]::WriteAllText((Join-Path $repo 'bad.ps1'), "one`r`ntwo`r`n")
        git -C $repo add -A
        git -C $repo commit -q -m 'crlf'
        $r = Invoke-Script $validateEol @('-Root', $repo)
        $r.Code | Should -Be 1
        $r.Text | Should -Match 'FAIL bad.ps1'
    }

    It 'fails for a CRLF file on disk that is not committed yet' {
        [IO.File]::WriteAllText((Join-Path $repo 'skills/alpha/SKILL.md'), "---`r`nname: alpha`r`n---`r`n")
        $r = Invoke-Script $validateEol @('-Root', $repo)
        $r.Code | Should -Be 1
        $r.Text | Should -Match 'FAIL skills/alpha/SKILL.md'
    }

    It 'ignores binary files' {
        [IO.File]::WriteAllBytes((Join-Path $repo 'x.bin'), [byte[]](0, 13, 10, 0, 13, 10))
        git -C $repo add -A
        git -C $repo commit -q -m 'binary'
        (Invoke-Script $validateEol @('-Root', $repo)).Code | Should -Be 0
    }
}

Describe 'tag.ps1' {
    BeforeEach {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-FakeRepo $repo
    }

    It 'tags main after a bump, with -NoPush' {
        (Invoke-Script $bump @('-Version', '1.1.0', '-Root', $repo)).Code | Should -Be 0
        $r = Invoke-Script $tag @('-Root', $repo, '-NoPush')
        $r.Code | Should -Be 0
        git -C $repo cat-file -t v1.1.0 | Should -Be 'tag'
    }

    It 'tags any commit whose skills carry the version, whatever its message' {
        $r = Invoke-Script $tag @('-Root', $repo, '-NoPush')
        $r.Code | Should -Be 0
        git -C $repo cat-file -t v1.0.0 | Should -Be 'tag'
    }

    It 'refuses to tag while there are unreleased notes' {
        New-Item -ItemType Directory (Join-Path $repo '.changes/unreleased') -Force | Out-Null
        Set-Content (Join-Path $repo '.changes/unreleased/card-1.md') 'note'
        git -C $repo add -A
        git -C $repo commit -q -m 'note'
        $r = Invoke-Script $tag @('-Root', $repo, '-NoPush')
        $r.Code | Should -Not -Be 0
        $r.Text | Should -Match 'unreleased notes'
    }

    It 'refuses a branch other than main' {
        git -C $repo checkout -q -b feature
        $r = Invoke-Script $tag @('-Root', $repo, '-NoPush')
        $r.Code | Should -Not -Be 0
        $r.Text | Should -Match "not 'main'"
    }

    It 'refuses a HEAD that is not pushed, and pushes the tag when it is' {
        $remote = Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '.git')
        git init -q --bare $remote
        git -C $repo remote add origin $remote
        $r = Invoke-Script $tag @('-Root', $repo)
        $r.Code | Should -Not -Be 0
        git -C $repo push -q origin main
        $r = Invoke-Script $tag @('-Root', $repo)
        $r.Code | Should -Be 0
        git -C $remote tag --list v1.0.0 | Should -Be 'v1.0.0'
    }

    It 'refuses a tag that already exists' {
        (Invoke-Script $bump @('-Version', '1.1.0', '-Root', $repo)).Code | Should -Be 0
        git -C $repo tag v1.1.0
        $r = Invoke-Script $tag @('-Root', $repo, '-NoPush')
        $r.Code | Should -Not -Be 0
        $r.Text | Should -Match 'already exists'
    }
}
