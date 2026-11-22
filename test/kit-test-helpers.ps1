# Shared by the *.Tests.ps1 files: dot-source it in BeforeAll. Each test file installs the kit into its own scratch
# git repo (under the temp folder, deleted in AfterAll) and runs the launcher scripts there against the fake claude.cmd
# and codex.cmd in test/fixtures/fakebin, so worktrees, hooks and cleanup are real but no agent runs.
# State is in $global:KitTest (Pester runs each test file in its own scope, so a plain variable would not be shared).

$global:KitRoot = Split-Path $PSScriptRoot -Parent
$global:SliceScripts = '.claude/skills/slicemaster/scripts'

# A hook for the tests: records what it was given, in the worktree.
$global:RecordingHook = @'
$worktree = (Get-Location).Path
$main = (git worktree list --porcelain | Select-Object -First 1) -replace '^worktree ', ''
"$worktree|$main" | Set-Content (Join-Path $worktree 'hook-ran.txt')
'@

function Invoke-Script([string]$Script, [string[]]$ScriptArgs = @()) {
    $out = & pwsh -NoProfile -File $Script @ScriptArgs 2>&1 | Out-String
    [pscustomobject]@{ Code = $LASTEXITCODE; Text = $out }
}

function Invoke-Slice([string[]]$ScriptArgs) { Invoke-Script "$SliceScripts/slice.ps1" $ScriptArgs }
function Invoke-SliceClaude([string[]]$ScriptArgs) { Invoke-Script "$SliceScripts/slice-claude.ps1" $ScriptArgs }

function Test-SamePath([string]$A, [string]$B) {
    $trim = '/', [IO.Path]::DirectorySeparatorChar
    [IO.Path]::GetFullPath($A).TrimEnd($trim) -ieq [IO.Path]::GetFullPath($B).TrimEnd($trim)
}

# A new scratch repo with one empty commit, the fake agents first on PATH, and the current folder set to it. The kit is
# not installed yet (see Install-Kit).
function New-ScratchRepo {
    $root = Join-Path ([IO.Path]::GetTempPath()) "orchestrator-lite-test-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    $global:KitTest = @{
        Root         = $root
        Repo         = Join-Path $root 'repo'
        FakeBin      = Join-Path $PSScriptRoot 'fixtures/fakebin'
        OriginalPath = $env:PATH
        StartDir     = (Get-Location).Path
    }
    New-Item -ItemType Directory $KitTest.Repo | Out-Null
    Set-Location $KitTest.Repo
    git init -q -b main
    git config user.email 'test@example.com'
    git config user.name 'kit test'
    git config commit.gpgsign false
    git commit -q --allow-empty -m init
    $env:PATH = "$($KitTest.FakeBin)$([IO.Path]::PathSeparator)$($KitTest.OriginalPath)"
    $env:CODEX_THREAD_ID = 'test-thread'
}

function Remove-ScratchRepo {
    $env:PATH = $KitTest.OriginalPath
    Clear-FakeEnv
    Remove-Item Env:CODEX_THREAD_ID -ErrorAction SilentlyContinue
    Set-Location $KitTest.StartDir
    Remove-Item $KitTest.Root -Recurse -Force -ErrorAction SilentlyContinue
}

# What `npx skills add --copy` leaves in a repo (the skill folders under .claude/skills), then the kit's init script.
function Install-Kit {
    $dest = Join-Path $KitTest.Repo '.claude/skills'
    New-Item -ItemType Directory $dest -Force | Out-Null
    Copy-Item (Join-Path $KitRoot 'skills/*') $dest -Recurse
    & pwsh -NoProfile -File (Join-Path $dest 'slicemaster/scripts/setup-repo.ps1') -Target $KitTest.Repo | Out-Null
    $LASTEXITCODE -eq 0
}

function New-TestCard {
    & pwsh -NoProfile -File .claude/skills/card-new/card-new.ps1 -Title 'Test card' -Description 'Intent: test.' -Ac 'one' | Out-Null
    git add -A
    git commit -q -m kit
}

# The usual set-up: scratch repo, kit installed, CARD-001, agent codex (slice.ps1 then runs Codex; slice-claude.ps1 is run directly).
# Saves the config so a test that changes it can put it back with Reset-Config.
function New-KitRepo {
    New-ScratchRepo
    if (-not (Install-Kit)) { throw 'setup-repo.ps1 failed' }
    New-TestCard
    Set-ConfigValue 'agent' 'codex'
    $KitTest.Config = Get-Content .orchestration/orchestration-config.json -Raw
}

function Reset-Config { Set-Content .orchestration/orchestration-config.json $KitTest.Config -NoNewline }

function Set-ConfigValue([string]$Name, [object]$Value) {
    $json = Get-Content .orchestration/orchestration-config.json -Raw | ConvertFrom-Json
    $json | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
    $json | ConvertTo-Json -Depth 5 | Set-Content .orchestration/orchestration-config.json
}

function Set-WorktreeValue([string]$Name, [string]$Value) {
    $json = Get-Content .orchestration/orchestration-config.json -Raw | ConvertFrom-Json
    $json.worktree | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
    $json | ConvertTo-Json -Depth 5 | Set-Content .orchestration/orchestration-config.json
}

# The hook is not committed: the default backend runs it from the main checkout. (Use-Worktrunk commits it.)
function Set-Hook([string]$Body) {
    [IO.File]::WriteAllText((Join-Path $KitTest.Repo '.orchestration/post-worktree-create.ps1'), $Body)
}

# Use Worktrunk (git-wt) to make worktrees: the fixture config files go in .config, the hook is committed (the worktree
# is a checkout of main, so it only sees committed files), and orchestration-config.json says so.
function Use-Worktrunk([string]$HookBody) {
    New-Item -ItemType Directory .config -Force | Out-Null
    Copy-Item (Join-Path $PSScriptRoot 'fixtures/worktrunk/*') .config
    Set-Hook $HookBody
    Set-WorktreeValue 'backend' 'git-wt'
    git add -A
    git commit -q -m 'use worktrunk'
}

function Get-WorktreeBase { Join-Path (Split-Path $KitTest.Repo -Parent) "$(Split-Path $KitTest.Repo -Leaf).worktrees" }
function Get-CodexWorktree { Join-Path (Get-WorktreeBase) 'card-001-codex' }
function Get-ClaudeWorktree { Join-Path (Get-WorktreeBase) 'card-001' }

function Start-CodexWorker { Invoke-Slice 'start', 'CARD-001' }
function Start-ClaudeWorker { Invoke-SliceClaude 'start', 'CARD-001', '-Orchestrator', 'test-orchestrator' }

# Remove what a start leaves behind, and put back what a test may have changed, so the next test starts clean.
function Reset-Workers {
    git worktree remove --force --force (Get-CodexWorktree) 2>$null
    git worktree remove --force --force (Get-ClaudeWorktree) 2>$null
    git worktree prune
    git branch -D card-001-codex worktree-card-001 2>$null | Out-Null
    Remove-Item (Join-Path (git rev-parse --git-common-dir) 'slice-workers') -Recurse -Force -ErrorAction SilentlyContinue
    Reset-Config
}

# The switches of the fake claude (see test/fixtures/fakebin/claude.cmd).
function Clear-FakeEnv {
    foreach ($name in 'FAKE_SESSION', 'FAKE_STATE', 'FAKE_AGENTS_OUT', 'FAKE_CLAUDE_LOG', 'FAKE_CLAUDE_FAIL', 'FAKE_CLAUDE_FAIL_ONLY') { Remove-Item "Env:$name" -ErrorAction SilentlyContinue }
}

# A Claude worker whose card is Done on main and which has a (fake, idle) session, with every claude call logged:
# the state `done` and `clean` act on. The caller undoes it with Undo-CardDone, Reset-Workers and Clear-FakeEnv.
function Start-FinishedClaudeWorker {
    Set-Hook ''
    $env:FAKE_CLAUDE_LOG = Join-Path $KitTest.Root "claude-$([guid]::NewGuid().ToString('N').Substring(0, 8)).log"
    $r = Start-ClaudeWorker
    if ($r.Code -ne 0) { throw "start failed: $($r.Text)" }
    Remove-Item $env:FAKE_CLAUDE_LOG -ErrorAction SilentlyContinue
    $env:FAKE_SESSION = 'card-001'
    Set-CardDone
}

# Mark the test card Done on main, as a worker's own commit would. Commits only the task file; Undo-CardDone puts it back.
function Set-CardDone {
    $KitTest.CardFile = (Get-ChildItem backlog/tasks -Filter 'card-001*' | Select-Object -First 1).FullName
    $KitTest.CardBefore = Get-Content $KitTest.CardFile -Raw
    (Get-Content $KitTest.CardFile) -replace '^status:.*$', 'status: Done' | Set-Content $KitTest.CardFile
    git commit -q -m 'card done' -- $KitTest.CardFile
}

function Undo-CardDone {
    Set-Content $KitTest.CardFile $KitTest.CardBefore -NoNewline
    git commit -q -m 'card not done' -- $KitTest.CardFile
}

# What the launcher asked the fake claude to do (set FAKE_CLAUDE_LOG first).
function Get-ClaudeLog { if (Test-Path $env:FAKE_CLAUDE_LOG) { Get-Content $env:FAKE_CLAUDE_LOG -Raw } else { '' } }

# A bare repo as origin, with main pushed. Remove-Origin takes it away again.
function Add-Origin {
    $KitTest.Bare = Join-Path $KitTest.Root 'remote.git'
    git init -q --bare -b main $KitTest.Bare
    git remote add origin $KitTest.Bare
    git push -q origin main
}

function Remove-Origin {
    git remote remove origin 2>$null
    git branch -D old newwork 2>$null | Out-Null
    Remove-Item $KitTest.Bare -Recurse -Force -ErrorAction SilentlyContinue
}
