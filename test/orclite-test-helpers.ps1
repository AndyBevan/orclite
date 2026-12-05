# Shared by the *.Tests.ps1 files: dot-source it in BeforeAll. Each test file installs orclite into its own scratch
# git repo (under the temp folder, deleted in AfterAll) and runs the launcher scripts there against the fake claude and
# codex in test/fixtures (fakebin: .cmd files for Windows; fakebin-sh: shell scripts for Linux), so worktrees, hooks and
# cleanup are real but no agent runs.
# State is in $global:OrcliteTest (Pester runs each test file in its own scope, so a plain variable would not be shared).
#
# One set of tests runs against either flavor of orclite's scripts: $env:ORCLITE_FLAVOR is 'ps1' (the default) or 'sh'. The
# tests are written for the ps1 flavor (script names ending .ps1, arguments like -DryRun); for sh, Invoke-Script maps those
# to the .sh script and --dry-run. The sh flavor needs bash, jq and a Linux (or macOS) host: run-tests.ps1 runs it in WSL
# from Windows. $global:OrcliteFlavor is a namespaced global on purpose: a test file must not clobber a script's own variables.

$global:OrcliteRoot = Split-Path $PSScriptRoot -Parent
$global:WrangleScripts = '.claude/skills/card-wrangler/scripts'
$global:OrcliteFlavor = if ($env:ORCLITE_FLAVOR) { $env:ORCLITE_FLAVOR } else { 'ps1' }
$global:ApplyFlag = if ($OrcliteFlavor -eq 'sh') { '--apply' } else { '-Apply' }

# A hook for the tests: records what it was given, in the worktree.
$global:RecordingHook = if ($OrcliteFlavor -eq 'sh') {
    @'
worktree=$(pwd)
main=$(git worktree list --porcelain | head -n 1 | sed 's/^worktree //')
echo "$worktree|$main" > "$worktree/hook-ran.txt"
'@
} else {
    @'
$worktree = (Get-Location).Path
$main = (git worktree list --porcelain | Select-Object -First 1) -replace '^worktree ', ''
"$worktree|$main" | Set-Content (Join-Path $worktree 'hook-ran.txt')
'@
}

# The tests name scripts and arguments the PowerShell way; for the sh flavor: x.ps1 -> x.sh, git-wt-ps1-compat.ps1 ->
# git-wt-sh-compat.sh, -DryRun -> --dry-run (but not a one-letter option such as -C).
function ConvertTo-FlavorScript([string]$Script) {
    if ($OrcliteFlavor -ne 'sh') { return $Script }
    $Script -replace '-ps1-compat\.ps1$', '-sh-compat.sh' -replace '\.ps1$', '.sh'
}

function ConvertTo-FlavorArg([string]$Arg) {
    if ($OrcliteFlavor -ne 'sh' -or $Arg -notmatch '^-([A-Z][A-Za-z]+)$') { return $Arg }
    '--' + ([regex]::Replace($Matches[1], '(?<!^)([A-Z])', '-$1')).ToLower()
}

function Invoke-Script([string]$Script, [string[]]$ScriptArgs = @()) {
    $out = if ($OrcliteFlavor -eq 'sh') {
        $converted = @($ScriptArgs | ForEach-Object { ConvertTo-FlavorArg $_ })
        & bash (ConvertTo-FlavorScript $Script) @converted 2>&1 | Out-String
    }
    else { & pwsh -NoProfile -File $Script @ScriptArgs 2>&1 | Out-String }
    [pscustomobject]@{ Code = $LASTEXITCODE; Text = $out }
}

function Invoke-Wrangle([string[]]$ScriptArgs) { Invoke-Script "$WrangleScripts/wrangle.ps1" $ScriptArgs }
function Invoke-WrangleClaude([string[]]$ScriptArgs) { Invoke-Script "$WrangleScripts/wrangle-claude.ps1" $ScriptArgs }

function Test-SamePath([string]$A, [string]$B) {
    $trim = '/', [IO.Path]::DirectorySeparatorChar
    [IO.Path]::GetFullPath($A).TrimEnd($trim) -ieq [IO.Path]::GetFullPath($B).TrimEnd($trim)
}

# A new scratch repo with one empty commit, the fake agents first on PATH, and the current folder set to it. Orclite is
# not installed yet (see Install-Orclite).
function New-ScratchRepo {
    $root = Join-Path ([IO.Path]::GetTempPath()) "orclite-test-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    $global:OrcliteTest = @{
        Root         = $root
        Repo         = Join-Path $root 'repo'
        FakeBin      = Join-Path $PSScriptRoot $(if ($IsWindows) { 'fixtures/fakebin' } else { 'fixtures/fakebin-sh' })
        OriginalPath = $env:PATH
        StartDir     = (Get-Location).Path
    }
    New-Item -ItemType Directory $OrcliteTest.Repo | Out-Null
    Set-Location $OrcliteTest.Repo
    git init -q -b main
    git config user.email 'test@example.com'
    git config user.name 'orclite test'
    git config commit.gpgsign false
    git config core.autocrlf false
    git commit -q --allow-empty -m init
    $env:PATH = "$($OrcliteTest.FakeBin)$([IO.Path]::PathSeparator)$($OrcliteTest.OriginalPath)"
    $env:CODEX_THREAD_ID = 'test-thread'
}

function Remove-ScratchRepo {
    $env:PATH = $OrcliteTest.OriginalPath
    Clear-FakeEnv
    Remove-Item Env:CODEX_THREAD_ID -ErrorAction SilentlyContinue
    Set-Location $OrcliteTest.StartDir
    Remove-Item $OrcliteTest.Root -Recurse -Force -ErrorAction SilentlyContinue
}

# What `npx skills add --copy` leaves in a repo (the skill folders under .claude/skills), then orclite's init script.
function Install-Orclite {
    $dest = Join-Path $OrcliteTest.Repo '.claude/skills'
    New-Item -ItemType Directory $dest -Force | Out-Null
    Copy-Item (Join-Path $OrcliteRoot 'skills/*') $dest -Recurse
    $setup = Join-Path $dest 'card-wrangler/scripts/setup-repo'
    if ($OrcliteFlavor -eq 'sh') { & bash "$setup.sh" --target $OrcliteTest.Repo --flavor sh | Out-Null }
    else { & pwsh -NoProfile -File "$setup.ps1" -Target $OrcliteTest.Repo | Out-Null }
    $LASTEXITCODE -eq 0
}

function New-TestCard {
    if ($OrcliteFlavor -eq 'sh') { & bash .claude/skills/card-new/card-new.sh --title 'Test card' --description 'Intent: test.' --ac 'one' | Out-Null }
    else { & pwsh -NoProfile -File .claude/skills/card-new/card-new.ps1 -Title 'Test card' -Description 'Intent: test.' -Ac 'one' | Out-Null }
    git add -A
    git commit -q -m orclite
}

# The usual set-up: scratch repo, orclite installed, CARD-001, agent codex (wrangle.ps1 then runs Codex; wrangle-claude.ps1 is run directly).
# Saves the config so a test that changes it can put it back with Reset-Config.
function New-OrcliteRepo {
    New-ScratchRepo
    if (-not (Install-Orclite)) { throw 'setup-repo failed' }
    New-TestCard
    Set-ConfigValue 'agent' 'codex'
    $OrcliteTest.Config = Get-Content .orclite/config.json -Raw
}

function Reset-Config { Set-Content .orclite/config.json $OrcliteTest.Config -NoNewline }

function Set-ConfigValue([string]$Name, [object]$Value) {
    $json = Get-Content .orclite/config.json -Raw | ConvertFrom-Json
    $json | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
    $json | ConvertTo-Json -Depth 5 | Set-Content .orclite/config.json
}

function Set-WorktreeValue([string]$Name, [string]$Value) {
    $json = Get-Content .orclite/config.json -Raw | ConvertFrom-Json
    $json.worktree | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
    $json | ConvertTo-Json -Depth 5 | Set-Content .orclite/config.json
}

# The hook (post-worktree-create.ps1 or .sh) is not committed: the git-scripts manager runs it from the main checkout.
# (Use-Worktrunk commits it.) A bash script needs LF endings, whatever the endings of the test file the body came from.
function Get-HookPath { Join-Path $OrcliteTest.Repo ".orclite/hooks/post-worktree-create.$OrcliteFlavor" }

function Set-Hook([string]$Body) {
    [IO.File]::WriteAllText((Get-HookPath), $(if ($OrcliteFlavor -eq 'sh') { $Body -replace "`r`n", "`n" } else { $Body }))
}

function Remove-Hook { Remove-Item (Get-HookPath) -ErrorAction SilentlyContinue }

# Use Worktrunk (git-wt) to make worktrees: the fixture config files go in .config, the hook is committed (the worktree
# is a checkout of main, so it only sees committed files), and config.json says so.
function Use-Worktrunk([string]$HookBody) {
    New-Item -ItemType Directory .config -Force | Out-Null
    Copy-Item (Join-Path $PSScriptRoot $(if ($OrcliteFlavor -eq 'sh') { 'fixtures/worktrunk-sh/*' } else { 'fixtures/worktrunk/*' })) .config
    Set-Hook $HookBody
    Set-WorktreeValue 'manager' 'worktrunk'
    git add -A
    git commit -q -m 'use worktrunk'
}

function Get-WorktreeBase { Join-Path (Split-Path $OrcliteTest.Repo -Parent) "$(Split-Path $OrcliteTest.Repo -Leaf).worktrees" }
function Get-CodexWorktree { Join-Path (Get-WorktreeBase) 'card-001-codex' }
function Get-ClaudeWorktree { Join-Path (Get-WorktreeBase) 'card-001' }

function Start-CodexWorker { Invoke-Wrangle 'start', 'CARD-001' }
function Start-ClaudeWorker { Invoke-WrangleClaude 'start', 'CARD-001', '-Orchestrator', 'test-orchestrator' }

# Remove what a start leaves behind, and put back what a test may have changed, so the next test starts clean.
function Reset-Workers {
    git worktree remove --force --force (Get-CodexWorktree) 2>$null
    git worktree remove --force --force (Get-ClaudeWorktree) 2>$null
    git worktree prune
    git branch -D card-001-codex worktree-card-001 2>$null | Out-Null
    Remove-Item (Join-Path (git rev-parse --git-common-dir) 'wrangle-workers') -Recurse -Force -ErrorAction SilentlyContinue
    Reset-Config
}

# The switches of the fake claude (see test/fixtures/fakebin/claude.cmd).
function Clear-FakeEnv {
    foreach ($name in 'FAKE_SESSION', 'FAKE_STATE', 'FAKE_AGENTS_OUT', 'FAKE_AGENTS_FAIL', 'FAKE_CLAUDE_LOG', 'FAKE_CLAUDE_FAIL', 'FAKE_CLAUDE_FAIL_ONLY') { Remove-Item "Env:$name" -ErrorAction SilentlyContinue }
}

# A Claude worker whose card is Done on main and which has a (fake, idle) session, with every claude call logged:
# the state `done` and `clean` act on. The caller undoes it with Undo-CardDone, Reset-Workers and Clear-FakeEnv.
function Start-FinishedClaudeWorker {
    Set-Hook ''
    $env:FAKE_CLAUDE_LOG = Join-Path $OrcliteTest.Root "claude-$([guid]::NewGuid().ToString('N').Substring(0, 8)).log"
    $r = Start-ClaudeWorker
    if ($r.Code -ne 0) { throw "start failed: $($r.Text)" }
    Remove-Item $env:FAKE_CLAUDE_LOG -ErrorAction SilentlyContinue
    $env:FAKE_SESSION = 'card-001'
    Set-CardDone
}

# Mark the test card Done on main, as a worker's own commit would. Commits only the task file; Undo-CardDone puts it back.
function Set-CardDone {
    # Already Done (an earlier test in the same sequence did it): leave it, and keep the stored original for Undo-CardDone.
    if ($OrcliteTest.CardFile -and (Get-Content $OrcliteTest.CardFile -Raw) -match '(?m)^status:\s*Done\s*$') { return }
    $OrcliteTest.CardFile = (Get-ChildItem backlog/tasks -Filter 'card-001*' | Select-Object -First 1).FullName
    $OrcliteTest.CardBefore = Get-Content $OrcliteTest.CardFile -Raw
    (Get-Content $OrcliteTest.CardFile) -replace '^status:.*$', 'status: Done' | Set-Content $OrcliteTest.CardFile
    git commit -q -m 'card done' -- $OrcliteTest.CardFile
}

function Undo-CardDone {
    Set-Content $OrcliteTest.CardFile $OrcliteTest.CardBefore -NoNewline
    git commit -q -m 'card not done' -- $OrcliteTest.CardFile
}

# What the launcher asked the fake claude to do (set FAKE_CLAUDE_LOG first).
function Get-ClaudeLog { if (Test-Path $env:FAKE_CLAUDE_LOG) { Get-Content $env:FAKE_CLAUDE_LOG -Raw } else { '' } }

# A bare repo as origin, with main pushed. Remove-Origin takes it away again.
function Add-Origin {
    $OrcliteTest.Bare = Join-Path $OrcliteTest.Root 'remote.git'
    git init -q --bare -b main $OrcliteTest.Bare
    git remote add origin $OrcliteTest.Bare
    git push -q origin main
}

# Saves the scratch repo's .git and its bare remote (if Add-Origin made one) as they are now. Restore-RepoSnapshot puts them back
# with folder copies, which start no processes: a test's setup that takes a dozen git calls (and pushes) is built once per file
# in BeforeAll, then restored for each test. Only git state is saved, not the working files (Reset-Config covers config.json).
function Save-RepoSnapshot {
    $snap = Join-Path $OrcliteTest.Root 'snapshot'
    Remove-Item $snap -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory $snap | Out-Null
    Copy-Item (Join-Path $OrcliteTest.Repo '.git') (Join-Path $snap 'git') -Recurse
    if ($OrcliteTest.Bare) { Copy-Item $OrcliteTest.Bare (Join-Path $snap 'remote') -Recurse }
    $OrcliteTest.Snapshot = $snap
}

function Restore-RepoSnapshot {
    $snap = $OrcliteTest.Snapshot
    $dotGit = Join-Path $OrcliteTest.Repo '.git'
    Remove-Item $dotGit -Recurse -Force
    Copy-Item (Join-Path $snap 'git') $dotGit -Recurse
    if ($OrcliteTest.Bare) {
        Remove-Item $OrcliteTest.Bare -Recurse -Force -ErrorAction SilentlyContinue
        Copy-Item (Join-Path $snap 'remote') $OrcliteTest.Bare -Recurse
    }
}

function Remove-Origin {
    git remote remove origin 2>$null
    git branch -D old newwork 2>$null | Out-Null
    Remove-Item $OrcliteTest.Bare -Recurse -Force -ErrorAction SilentlyContinue
}
