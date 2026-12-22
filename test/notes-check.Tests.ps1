# eng/hooks (the pre-push release note check) against small fake git repos in TestDrive. Run through run-tests.ps1.
BeforeAll {
    $hooks = Join-Path (Split-Path $PSScriptRoot -Parent) 'eng/hooks'

    function Add-Commit([string]$File, [string]$Message) {
        $path = Join-Path $root $File
        New-Item -ItemType Directory (Split-Path $path) -Force | Out-Null
        Add-Content $path 'x'
        git -C $root add -A
        git -C $root commit -q -m $Message
    }

    # A branch off main with one commit per file, merged back with a merge commit.
    function Add-Merge([string]$Name, [string[]]$Files) {
        git -C $root switch -q -c $Name
        foreach ($file in $Files) { Add-Commit $file "add $file" }
        git -C $root switch -q main
        git -C $root merge -q --no-ff $Name -m "Merge $Name"
    }

    # Runs the check as git would for a push of HEAD to $Ref, where the remote is at $base.
    function Invoke-Check([string]$Ref = 'refs/heads/main') {
        Push-Location $root
        try {
            $head = git rev-parse HEAD
            $out = "refs/heads/main $head $Ref $base" | & pwsh -NoProfile -File (Join-Path $hooks 'notes-check.ps1') 2>&1 | Out-String
            [pscustomobject]@{ Code = $LASTEXITCODE; Text = $out }
        }
        finally { Pop-Location }
    }
}

Describe 'notes-check' {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        git init -q -b main $root
        git -C $root config user.email 'test@example.com'
        git -C $root config user.name 'Test'
        git -C $root config core.autocrlf false
        Add-Commit '.changes/unreleased/old.md' 'init'
        $base = git -C $root rev-parse HEAD
    }

    It 'refuses a direct commit with no note' {
        Add-Commit 'a.txt' 'a'
        $r = Invoke-Check
        $r.Code | Should -Be 1
        $r.Text | Should -Match 'no release note'
    }

    It 'passes a direct commit with a new note' {
        Add-Commit 'a.txt' 'a'
        Add-Commit '.changes/unreleased/card-1.md' 'note'
        (Invoke-Check).Code | Should -Be 0
    }

    It 'does not count an edit to an existing note' {
        Add-Commit '.changes/unreleased/old.md' 'edit'
        (Invoke-Check).Code | Should -Be 1
    }

    It 'refuses a merge with no note' {
        Add-Merge 'f1' 'a.txt'
        (Invoke-Check).Code | Should -Be 1
    }

    It 'passes a merge with a note' {
        Add-Merge 'f1' 'a.txt', '.changes/unreleased/card-1.md'
        (Invoke-Check).Code | Should -Be 0
    }

    It 'needs a note from every merge' {
        Add-Merge 'f1' '.changes/unreleased/card-1.md'
        Add-Merge 'f2' 'b.txt'
        (Invoke-Check).Code | Should -Be 1
    }

    It 'passes a release commit without a note' {
        Add-Commit 'v.txt' 'Release v1.2.3'
        (Invoke-Check).Code | Should -Be 0
    }

    It 'refuses a direct commit with no note beside a merge that has one' {
        Add-Merge 'f1' '.changes/unreleased/card-1.md'
        Add-Commit 'a.txt' 'a'
        (Invoke-Check).Code | Should -Be 1
    }

    It 'does not count the notes a release commit moves' {
        New-Item -ItemType Directory (Join-Path $root '.changes/v1.0.0') | Out-Null
        git -C $root mv .changes/unreleased/old.md .changes/v1.0.0/old.md
        git -C $root commit -q -m 'Release v1.0.0'
        Add-Commit 'a.txt' 'a'
        (Invoke-Check).Code | Should -Be 1
    }

    It 'leaves a hooks path the clone already has' {
        Copy-Item -Recurse $hooks (Join-Path $root 'eng/hooks')
        git -C $root config core.hooksPath mine
        & pwsh -NoProfile -File (Join-Path $root 'eng/hooks/hooks-install.ps1') *> $null
        git -C $root config core.hooksPath | Should -Be 'mine'
    }

    It 'ignores pushes to other branches' {
        Add-Commit 'a.txt' 'a'
        (Invoke-Check 'refs/heads/feature').Code | Should -Be 0
    }

    It 'stops a real git push once hooks-install has run' {
        $remote = "$root.git"
        git init -q --bare -b main $remote
        git -C $root remote add origin $remote
        git -C $root push -q origin main
        Copy-Item -Recurse $hooks (Join-Path $root 'eng/hooks')
        & pwsh -NoProfile -File (Join-Path $root 'eng/hooks/hooks-install.ps1') | Out-Null
        Add-Commit 'a.txt' 'a'
        git -C $root push -q origin main 2>&1 | Out-Null
        $LASTEXITCODE | Should -Not -Be 0
        git -C $remote rev-list --count main | Should -Be 1
    }
}
