# wrangle-clean-remote.ps1 against a throwaway local bare remote (real git, real pushes and deletions). Run through run-tests.ps1.
BeforeAll {
    . (Join-Path $PSScriptRoot 'orclite-test-helpers.ps1')
    New-OrcliteRepo
    $cleanRemote = "$WrangleScripts/wrangle-clean-remote.ps1"

    # origin has main, a branch already merged into main ('old') and one that is not ('newwork'). Built once, then restored for each test.
    Add-Origin
    git branch old
    git push -q origin old
    git checkout -q -b newwork
    git commit -q --allow-empty -m 'unmerged work'
    git push -q origin newwork
    git checkout -q main
    Save-RepoSnapshot
}

AfterAll { Remove-ScratchRepo }

Describe "wrangle-clean-remote [$env:ORCLITE_FLAVOR]" {
    BeforeEach {
        Set-Location $OrcliteTest.Repo
        Restore-RepoSnapshot
    }

    AfterEach { Reset-Config }

    Describe 'wrangle-clean-remote' {
        It 'the report lists the merged branch, not the unmerged one, and deletes nothing' {
            $r = Invoke-Script $cleanRemote
            $r.Code | Should -Be 0
            $r.Text | Should -Match 'merged\s+old'
            $r.Text | Should -Not -Match 'merged\s+newwork'
            $r.Text | Should -Match "run with $ApplyFlag"
            git ls-remote --heads origin old | Should -Not -BeNullOrEmpty
        }

        It 'works from another folder' {
            Push-Location $OrcliteTest.Root
            try { $r = Invoke-Script (Join-Path $OrcliteTest.Repo $cleanRemote) }
            finally { Pop-Location }
            $r.Code | Should -Be 0
            $r.Text | Should -Match 'merged\s+old'
        }

        It '-Apply deletes the merged branch and keeps the unmerged branch and main' {
            $r = Invoke-Script $cleanRemote '-Apply'
            $r.Code | Should -Be 0
            $r.Text | Should -Match 'deleted 1 branch'
            git ls-remote --heads origin old | Should -BeNullOrEmpty
            git ls-remote --heads origin newwork | Should -Not -BeNullOrEmpty
            git ls-remote --heads origin main | Should -Not -BeNullOrEmpty
        }

        It '-Apply leaves the local branch' {
            Invoke-Script $cleanRemote '-Apply' | Out-Null
            git branch --list old | Should -Not -BeNullOrEmpty
        }

        It 'uses the configured main branch and the named remote' {
            git push -q origin main:refs/heads/trunk
            git remote rename origin upstream 2>$null
            try {
                Set-ConfigValue 'mainBranch' 'trunk'
                $r = Invoke-Script $cleanRemote @('-Remote', 'upstream')
            }
            finally { git remote rename upstream origin 2>$null }
            $r.Code | Should -Be 0
            $r.Text | Should -Match 'merged\s+old'
            $r.Text | Should -Not -Match 'merged\s+trunk'
        }

        It 'stops when the fetch fails' {
            git remote set-url origin (Join-Path $OrcliteTest.Root 'missing.git')
            $r = Invoke-Script $cleanRemote '-Apply'
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'could not fetch'
        }

        It 'leaves a squash-merged branch alone' {
            git merge -q --squash newwork 2>$null
            git commit -q --allow-empty -m 'squash newwork'
            git push -q origin main
            $r = Invoke-Script $cleanRemote '-Apply'
            $r.Code | Should -Be 0
            $r.Text | Should -Not -Match 'merged\s+newwork'
            git ls-remote --heads origin newwork | Should -Not -BeNullOrEmpty
        }

        It 'stops when the configured main branch does not exist on the remote' {
            Set-ConfigValue 'mainBranch' 'missing'
            $r = Invoke-Script $cleanRemote
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'does not exist'
        }

        It 'never deletes a branch matching protectedBranches' {
            git push -q origin main:refs/heads/release/v1
            Set-ConfigValue 'protectedBranches' @('release/*')
            $r = Invoke-Script $cleanRemote '-Apply'
            $r.Code | Should -Be 0
            $r.Text | Should -Not -Match 'merged\s+release/v1'
            git ls-remote --heads origin release/v1 | Should -Not -BeNullOrEmpty
        }

        It "never deletes the remote's default branch when mainBranch is a different branch" {
            git push -q origin main:refs/heads/develop
            Set-ConfigValue 'mainBranch' 'develop'
            git fetch -q origin
            $r = Invoke-Script $cleanRemote '-Apply'
            $r.Code | Should -Be 0
            git ls-remote --heads origin main | Should -Not -BeNullOrEmpty
        }

        It 'keeps a recovery ref for each deleted branch' {
            $tip = git rev-parse origin/old
            $r = Invoke-Script $cleanRemote '-Apply'
            $r.Code | Should -Be 0
            git rev-parse refs/wrangle-clean-remote/old | Should -Be $tip
        }

        It 'rejects a remote with a different push URL' {
            git remote set-url --push origin (Join-Path $OrcliteTest.Root 'other.git')
            $r = Invoke-Script $cleanRemote
            $r.Code | Should -Not -Be 0
            $r.Text | Should -Match 'matching fetch and push URL'
        }
    }
}
