# eng/release/validate-line-endings.ps1 against small fake git repos in TestDrive. Run through run-tests.ps1.
BeforeAll {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    $validate = Join-Path $repoRoot 'eng/release/validate-line-endings.ps1'

    # A fake git repo with a committed LF file. [IO.File]::WriteAllText keeps the bytes exactly as given (Set-Content would write CRLF on Windows).
    function New-FakeRepo([string]$Root) {
        New-Item -ItemType Directory $Root -Force | Out-Null
        git -C $Root init -q
        git -C $Root config user.email 'test@example.com'
        git -C $Root config user.name 'Test'
        git -C $Root config core.autocrlf false
        [IO.File]::WriteAllText((Join-Path $Root 'ok.txt'), "one`ntwo`n")
        Save-All $Root
    }

    function Save-All([string]$Root) {
        git -C $Root add -A
        git -C $Root commit -q -m 'commit'
    }

    function Invoke-Validate([string]$Root) {
        $out = & pwsh -NoProfile -File $validate -Root $Root 2>&1 | Out-String
        [pscustomobject]@{ Code = $LASTEXITCODE; Text = $out }
    }
}

Describe 'validate-line-endings' {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-FakeRepo $root
    }

    It 'passes when every file is LF' {
        $r = Invoke-Validate $root
        $r.Code | Should -Be 0
        $r.Text | Should -Match 'OK'
    }

    It 'fails and names a committed CRLF file' {
        [IO.File]::WriteAllText((Join-Path $root 'bad.txt'), "one`r`ntwo`r`n")
        Save-All $root
        $r = Invoke-Validate $root
        $r.Code | Should -Be 1
        $r.Text | Should -Match 'FAIL bad\.txt'
        $r.Text | Should -Not -Match 'FAIL ok\.txt'
    }

    It 'fails for an uncommitted CRLF file on disk' {
        [IO.File]::WriteAllText((Join-Path $root 'ok.txt'), "one`r`ntwo`r`n")
        $r = Invoke-Validate $root
        $r.Code | Should -Be 1
        $r.Text | Should -Match 'FAIL ok\.txt'
        $r.Text | Should -Match 'working tree crlf'
    }

    It 'ignores binary files' {
        [IO.File]::WriteAllBytes((Join-Path $root 'data.bin'), [byte[]](0, 13, 10, 1, 13, 10, 0))
        Save-All $root
        $r = Invoke-Validate $root
        $r.Code | Should -Be 0
        $r.Text | Should -Match 'OK'
    }
}
