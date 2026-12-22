# eng/release/notes-collect.ps1 and notes-build.ps1 against a small fake git repo in TestDrive. Run through run-tests.ps1.
BeforeAll {
    $release = Join-Path (Split-Path $PSScriptRoot -Parent) 'eng/release'
    $collect = Join-Path $release 'notes-collect.ps1'
    $build = Join-Path $release 'notes-build.ps1'
}

Describe 'release notes scripts' {
    BeforeEach {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        git init -q -b main $repo
        git -C $repo config user.email 'test@example.com'
        git -C $repo config user.name 'Test'
        git -C $repo config core.autocrlf false
        New-Item -ItemType Directory (Join-Path $repo '.changes/unreleased') -Force | Out-Null
        Set-Content (Join-Path $repo '.changes/unreleased/card-1.md') 'First change.'
        Set-Content (Join-Path $repo '.changes/unreleased/card-2.md') "Second change,`nover two lines."
        git -C $repo add -A
        git -C $repo commit -q -m 'notes'
        $out = Join-Path $TestDrive 'notes.md'
    }

    It 'moves the unreleased notes to the version folder, staged' {
        & pwsh -NoProfile -File $collect -Version 1.1.0 -Root $repo | Out-Null
        git -C $repo commit -q -m 'Release v1.1.0'
        git -C $repo ls-files -- .changes | Should -Be '.changes/v1.1.0/card-1.md', '.changes/v1.1.0/card-2.md'
        git -C $repo status --porcelain | Should -BeNullOrEmpty
    }

    It 'builds a bullet for each note of the tag only' {
        & pwsh -NoProfile -File $collect -Version 1.1.0 -Root $repo | Out-Null
        Set-Content (Join-Path $repo '.changes/unreleased/card-3.md') 'Not released.' -ErrorAction SilentlyContinue
        & pwsh -NoProfile -File $build -Tag v1.1.0 -OutFile $out -Root $repo
        (Get-Content $out) | Should -Be '- First change.', '- Second change,', '  over two lines.'
    }

    It 'refuses to add notes to a version already tagged' {
        git -C $repo tag v1.0.0
        & pwsh -NoProfile -File $collect -Version 1.0.0 -Root $repo *> $null
        $LASTEXITCODE | Should -Not -Be 0
        git -C $repo status --porcelain | Should -BeNullOrEmpty
    }

    It 'says so when a tag has no notes' {
        & pwsh -NoProfile -File $build -Tag v9.9.9 -OutFile $out -Root $repo
        Get-Content $out | Should -Be 'No release notes.'
    }
}
