# Shared by wrangle-claude.ps1 and wrangle-codex.ps1: dot-source it, do not run it.

. (Join-Path $PSScriptRoot 'repo-root.ps1')

# orclite lives in the card-wrangler skill folder (scripts/ and kickoff/), wherever it was installed. What the repo owns
# and edits is in .orclite/ at the repo root (see Get-RepoRoot): config.json,
# post-worktree-create.ps1, pre-push-check.ps1 and KICKOFF_CUSTOM.md.
function Get-OrcliteDir { Join-Path (Get-RepoRoot) '.orclite' }
$KickoffDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'kickoff'

function Fail([string]$Message) {
    Write-Host "FAIL: $Message" -ForegroundColor Red
    exit 1
}

# The lines between the first two '---' lines of a task file: its YAML frontmatter. Everything else in the file (the
# description, notes) is ignored, so text there can never be mistaken for a field.
function Get-Frontmatter([string[]]$Lines) {
    if (-not $Lines -or $Lines[0].Trim() -ne '---') { return @() }
    $end = 1
    while ($end -lt $Lines.Count -and $Lines[$end].Trim() -ne '---') { $end++ }
    if ($end -le 1) { return @() }
    @($Lines[1..($end - 1)])
}

# The frontmatter value of a one-line key, e.g. 'title'. YAML single quotes are undone ('' -> ').
function Get-TaskField([string]$TaskFile, [string]$Key) {
    $line = Get-Frontmatter (Get-Content $TaskFile) | Where-Object { $_ -match "^${Key}:\s*\S" } | Select-Object -First 1
    if (-not $line) { return $null }
    $value = ($line -replace "^${Key}:\s*", '').Trim()
    if ($value -match "^'(.*)'$") { $value = $Matches[1] -replace "''", "'" }
    elseif ($value -match '^"(.*)"$') { $value = $Matches[1] -replace '\\"', '"' }
    $value
}

# The repo a card's 'repo:<name>' label names (e.g. 'repo:product-a' or 'repo:AndyBevan/product-a'), or $null. The label is a
# block list item ('  - repo:product-a') or in a flow list ('labels: [repo:product-a]'), in the frontmatter only.
function Get-CardRepoLabel([string]$TaskFile) {
    foreach ($line in Get-Frontmatter (Get-Content $TaskFile)) {
        if ($line -match '^\s+-\s+["'']?repo:([^\s"'']+)' -or $line -match '^labels:\s*\[.*?(?<![\w-])["'']?repo:([^\s,\]"'']+)') { return $Matches[1].Trim() }
    }
    $null
}

# 'CARD-040: Minimal task runner'
function Get-CardTitle([string]$TaskFile) {
    $id = Get-TaskField $TaskFile 'id'
    $title = Get-TaskField $TaskFile 'title'
    if (-not $id -or -not $title) { Fail "$TaskFile has no id or title in its frontmatter" }
    "${id}: $title"
}

# Repo-specific values (task folder, branch) live in
# .orclite/config.json, not in the md files. tasksDir, workflowMode and worktree.baseDir are required. mainBranch defaults to
# main. The other (conventionsFile) are needed only if KICKOFF.md
# use their placeholders.
function Get-Config {
    $configPath = Join-Path (Get-OrcliteDir) 'config.json'
    if (-not (Test-Path $configPath)) { Fail "config not found: $configPath" }
    $config = Get-Content $configPath -Raw | ConvertFrom-Json
    if (-not $config.PSObject.Properties['tasksDir']) { Fail "config.json has no 'tasksDir'" }
    $config
}

# $null when the config has no such key (a bare property read throws under strict mode).
function Get-ConfigValue($Config, [string]$Key) {
    if ($Config.PSObject.Properties[$Key]) { $Config.$Key }
}

# --- multi-repo (config.json 'enableMultiRepo': true) ---------------------------------------------------
# The orchestrator repo is the one these scripts are installed in: it holds config.json and the cards. A card may name
# another repo with a 'repo:<name>' label, and the worker then builds in a worktree of that repo. $repo is the repo
# the worker builds in (the orchestrator itself unless the card names another); Get-RepoRoot is always the orchestrator.
# With the flag off or no 'repo:' label, nothing here changes how a card is handled.

function Test-MultiRepo { (Get-ConfigValue (Get-Config) 'enableMultiRepo') -eq $true }

# True when the current card builds in a repo other than the orchestrator.
function Test-ExternalRepo { [bool]($script:target -and $script:target.External) }

function Expand-HomePath([string]$Path) {
    if ($Path -match '^~(?=$|[\\/])') { $Path = $HOME + $Path.Substring(1) }
    [IO.Path]::GetFullPath($Path, (Get-RepoRoot))
}

# config.json 'repos.root': the folder with repos/ (the clones) and workspaces/ (the worktrees).
function Get-ReposRoot {
    $node = Get-ConfigValue (Get-Config) 'repos'
    if (-not $node -or -not $node.PSObject.Properties['root'] -or -not [string]$node.root) {
        throw "config.json has 'enableMultiRepo': true but no 'repos.root' (for example ""repos"": { ""root"": ""~/orclite"" })"
    }
    Expand-HomePath ([string]$node.root)
}

# repos.json in .orclite/ (config.json 'repos.catalog' names another file): { "repos": { "<name>": { "path", "mainBranch" } } }.
function Get-RepoCatalogEntry([string]$Name) {
    $node = Get-ConfigValue (Get-Config) 'repos'
    $file = if ($node.PSObject.Properties['catalog'] -and [string]$node.catalog) { [string]$node.catalog } else { 'repos.json' }
    $path = Join-Path (Get-OrcliteDir) $file
    if (-not (Test-Path $path)) { throw "repo '$Name' is not in the catalog: $path does not exist" }
    $catalog = Get-Content $path -Raw | ConvertFrom-Json
    if (-not $catalog.PSObject.Properties['repos'] -or -not $catalog.repos.PSObject.Properties[$Name]) { throw "repo '$Name' is not in $path" }
    $catalog.repos.$Name
}

# Where the card's worker builds: Name, Path (the repo's top level), MainBranch and ConventionsFile (each $null to use
# config.json's) and External.
# A card with no 'repo:' label, or any card when the flag is off, builds in the orchestrator repo. 'repo:<name>' is looked up
# in repos.json; 'repo:owner/name' is the existing clone at <repos.root>/repos/<name>. Throws if the repo cannot be found.
function Resolve-CardRepo([string]$TaskFile) {
    $orchestrator = Get-RepoRoot
    $own = [pscustomobject]@{ Name = [IO.Path]::GetFileName($orchestrator); Path = $orchestrator; MainBranch = $null; ConventionsFile = $null; External = $false }
    if (-not (Test-MultiRepo)) { return $own }
    $spec = Get-CardRepoLabel $TaskFile
    if (-not $spec) { return $own }
    $root = Get-ReposRoot
    $mainBranch = $null
    $conventions = $null
    if ($spec -match '^[\w.-]+/([\w.-]+)$') {
        $repoName = $Matches[1]
        $path = Join-Path $root "repos/$repoName"
    }
    elseif ($spec -match '^[\w.-]+$') {
        $repoName = $spec
        $entry = Get-RepoCatalogEntry $spec
        $path = if ($entry.PSObject.Properties['path'] -and [string]$entry.path) { Expand-HomePath ([string]$entry.path) } else { Join-Path $root "repos/$repoName" }
        if ($entry.PSObject.Properties['mainBranch'] -and [string]$entry.mainBranch) { $mainBranch = [string]$entry.mainBranch }
        if ($entry.PSObject.Properties['conventionsFile'] -and [string]$entry.conventionsFile) { $conventions = [string]$entry.conventionsFile }
    }
    else { throw "'repo:$spec' in $TaskFile is not a repo name or owner/name" }
    if ($repoName -in '.', '..') { throw "'repo:$spec' in $TaskFile is not a repo name or owner/name" }
    $top = if (Test-Path $path -PathType Container) { git -C $path rev-parse --show-toplevel 2>$null }
    if (-not $top) { throw "repo '$spec' is not cloned at $path (clone it there, or set 'path' for it in repos.json)" }
    [pscustomobject]@{ Name = $repoName; Path = [IO.Path]::GetFullPath($top); MainBranch = $mainBranch; ConventionsFile = $conventions; External = $true }
}

# Sets $repo (and $target) for the card in $TaskFile. Throws if its repo cannot be found.
function Set-CardRepo([string]$TaskFile) {
    $script:target = Resolve-CardRepo $TaskFile
    $script:repo = $script:target.Path
}

# A worker needs the repo's own hooks (.orclite/hooks, made by setup-repo): without them it would build in an
# unprepared worktree. Only a repo other than the orchestrator can be missing them here.
function Assert-RepoSetUp {
    if (-not (Test-ExternalRepo)) { return }
    if (-not (Get-ChildItem (Join-Path $repo '.orclite/hooks') -Filter 'post-worktree-create.*' -ErrorAction SilentlyContinue)) {
        Fail "repo '$($script:target.Name)' is not set up for orclite (no .orclite/hooks). Run once: pwsh $(Join-Path $PSScriptRoot 'setup-repo.ps1') -Target $repo"
    }
}

# Find the task file for CARD-40 / card-040 / 40 in the configured task folder. Exactly one must match, so a typo
# fails here rather than launching a worker on the wrong task.
function Resolve-TaskFile([string]$Id, $Config) {
    if ($Id -notmatch '^(?:card-)?0*(\d+)$') { Fail "'$Id' is not a task id (use CARD-40, card-040 or 40)" }
    $number = $Matches[1]
    $tasksDir = Join-Path (Get-RepoRoot) $Config.tasksDir
    $found = @(Get-ChildItem $tasksDir -Filter 'card-*.md' -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match "^card-0*$number - " })
    if ($found.Count -ne 1) { Fail "expected one task file for '$Id' in $($Config.tasksDir) (config.json), found $($found.Count)" }
    $found[0].FullName
}

# The one place the launchers make worktrees. 'worktree.manager' in config.json picks what makes them: 'git-scripts'
# (the default: git-wt-ps1-compat.ps1 over git-wt.ps1, plain git, which also runs post-worktree-create.ps1) or 'worktrunk'
# (which runs whatever hooks its own config names). Both take git-wt's command line and print its JSON. The older
# 'worktree.backend' setting is still read when 'manager' is absent: 'git-wt-ps1' and 'git-wt-sh' mean git-scripts, 'git-wt' means worktrunk.
function Invoke-GitWt([string[]]$Arguments) {
    $node = Get-ConfigValue (Get-Config) 'worktree'
    $legacy = @{ 'git-wt-ps1' = 'git-scripts'; 'git-wt-sh' = 'git-scripts'; 'git-wt' = 'worktrunk' }
    $setting = 'worktree.manager'
    # An empty manager counts as absent, as in the sh launcher.
    $manager = if ($node -and $node.PSObject.Properties['manager'] -and [string]$node.manager) { [string]$node.manager }
               elseif ($node -and $node.PSObject.Properties['backend'] -and [string]$node.backend) { $setting = 'worktree.backend'; $old = [string]$node.backend; if ($legacy.ContainsKey($old)) { $legacy[$old] } else { $old } }
               else { 'git-scripts' }
    $output = switch ($manager) {
        'git-scripts' { & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'git-wt-ps1-compat.ps1') -C $repo @Arguments }
        'worktrunk'   { & git-wt -C $repo -y @Arguments }
        default       { throw "config.json '$setting' is '$manager': set 'worktree.manager' to 'git-scripts' or 'worktrunk'" }
    }
    if ($LASTEXITCODE -ne 0) { throw "$manager $($Arguments -join ' ') failed (exit $LASTEXITCODE)" }
    $output
}

# The prefix of a Claude worker's branch: worktree.branchPrefix in config.json, else 'worktree-'.
function Get-BranchPrefix {
    $node = Get-ConfigValue (Get-Config) 'worktree'
    if ($node -and $node.PSObject.Properties['branchPrefix']) { $node.branchPrefix } else { 'worktree-' }
}

# Where a worker's worktree is: <worktree.baseDir>/<Name>. worktree.baseDir in config.json is required, relative
# to the repo; {repo} is the repo folder name. A card in another repo (multi-repo) goes in <repos.root>/workspaces/<repo>/<Name> instead.
function Get-WorktreePath([string]$Name) {
    if (Test-ExternalRepo) { return Join-Path (Get-ReposRoot) "workspaces/$($script:target.Name)/$Name" }
    $node = Get-ConfigValue (Get-Config) 'worktree'
    if (-not $node -or -not $node.PSObject.Properties['baseDir']) { Fail "config.json has no 'worktree.baseDir'" }
    $base = $node.baseDir.Replace('{repo}', [IO.Path]::GetFileName($repo))
    Join-Path ([IO.Path]::GetFullPath($base, $repo)) $Name
}

# Makes the branch and worktree, from $Base. Returns the worktree path.
function New-Worktree([string]$Path, [string]$Branch, [string]$Base) {
    $json = Invoke-GitWt @('switch', $Branch, '--create', '--base', $Base, '--path', $Path, '--no-cd', '--format', 'json') | Out-String
    ($json | ConvertFrom-Json).path
}

# Leave nothing half-made after a failed start, so a retry starts clean: remove the worktree and its branch.
function Remove-HalfMadeWorktree([string]$Path, [string]$Branch) {
    git -C $repo worktree remove --force --force $Path 2>$null
    git -C $repo branch -D $Branch 2>$null | Out-Null
}

# Makes a worker's branch and worktree from the main branch. On failure nothing is left behind and the script fails.
function New-WorkerWorktree([string]$Worktree, [string]$Branch) {
    try { $null = New-Worktree $Worktree $Branch (Get-MainBranch) }
    catch {
        if (Test-Path $Worktree) { Remove-HalfMadeWorktree $Worktree $Branch }
        Fail "could not create worktree $Worktree`: $($_.Exception.Message)"
    }
}

# Why `clean` must leave a worker alone, or $null if it can go. $StillRunning is the agent's own answer (its wording of
# "still running"), or $null when the worker is not running.
function Get-CleanSkipReason($Card, [string]$Branch, [string]$Worktree, [string]$Target, [string]$StillRunning) {
    if ($StillRunning) { return $StillRunning }
    if (-not (git -C $repo rev-parse --verify -q $Branch)) { return "no branch $Branch" }
    if (-not (Test-Merged $Branch $Target)) { return "$Branch is not merged into $Target" }
    if (-not (Test-CardDone $Card $Target)) { return "the card is not marked Done on $Target" }
    Get-WorktreeBlocker $Worktree $Target
}

# Why a worker's worktree must not be removed: uncommitted changes (tracked or untracked), or a HEAD that is not merged
# into $Target. Nothing if it is safe, or if there is no worktree.
function Get-WorktreeBlocker([string]$Worktree, [string]$Target) {
    if (-not (Test-Path $Worktree -PathType Container)) { return }
    # A folder git no longer knows (for example left behind by a removal that was interrupted) has no .git file.
    if (-not (Test-Path (Join-Path $Worktree '.git'))) { return 'leftover folder, not a git worktree (delete it by hand, then run again)' }
    if (git -C $Worktree status --porcelain --untracked-files=all) { return 'worktree has uncommitted changes' }
    $head = git -C $Worktree rev-parse HEAD
    if (-not (Test-Merged $head $Target)) { return "worktree HEAD is not merged into $Target" }
}

# Deletes a folder, trying again with a growing wait (0.4s doubling to 3s, six tries, about 11s in all) because Windows
# deletes fail while a process is still exiting. Returns whether it is gone; never throws, so the caller can leave it be.
function Remove-FolderWithRetry([string]$Path) {
    $delay = 0.4
    for ($try = 1; $try -le 6; $try++) {
        if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue }
        if (-not (Test-Path -LiteralPath $Path)) { return $true }
        if ($try -lt 6) { Start-Sleep -Milliseconds ([int]($delay * 1000)); $delay = [Math]::Min($delay * 2, 3) }
    }
    $false
}

# Removes a worker's worktree (if it has one) and then its branch. If the worktree is still there afterwards, the branch
# is kept and this returns $false.
function Remove-WorktreeAndBranch([string]$Worktree, [string]$Branch) {
    if (Test-Path $Worktree -PathType Container) {
        # Recheck just before removing: --force --force discards anything added since the safety checks ran.
        if (git -C $Worktree status --porcelain --untracked-files=all) { Write-Host "  $Worktree changed since it was checked, not removed" -ForegroundColor Yellow; return $false }
        git -C $repo worktree remove --force --force $Worktree
        if (Test-Path $Worktree) {
            # On Windows the stopped session's process can hold the folder for a moment after it is killed, and git removes
            # the files but not the folder (and has already forgotten the worktree). Wait for it, then clean up what is left.
            if (-not (Remove-FolderWithRetry $Worktree)) { Write-Host "  could not remove $Worktree" -ForegroundColor Yellow; return $false }
            git -C $repo worktree prune
        }
    }
    git -C $repo branch -D $Branch 2>&1 | Out-Null
    $true
}

# --- the worker lifecycle ---------------------------------------------------------------------------------
# The steps and their order are fixed here. What differs between Claude and Codex is in the hooks each agent script
# defines (see the hooks section of wrangle-claude and wrangle-codex). The agent script sets $Verb, $Task, $Message and $DryRun; Invoke-Verb runs it.

function Start-Worker {
    Assert-RepoSetUp
    Assert-TaskCommitted
    $card = Get-CurrentCard
    $orchestrator = Get-OrchestratorName
    $branch = Get-WorkerBranch $card
    $worktree = Get-WorkerWorktree $card
    if ((Test-WorkerExists $card) -or (Test-Path $worktree)) { Fail "worker '$name' already exists (wrangle.ps1 done $Task removes it)" }
    $prompt = Get-Prompt (Get-CardTitle $cardFile) (Get-TaskField $cardFile 'id') (Get-TaskPath) $name (Get-CodeReviewInstruction) (Get-ReportInstruction $orchestrator)
    Write-Host "start '$name' in $worktree (branch $branch, orchestrator $orchestrator)"
    if ($DryRun) { Write-Host '--- prompt ---'; Write-Host $prompt; return }

    New-WorkerWorktree $worktree $branch
    try { Write-Host (Start-Agent $worktree $prompt) }
    catch {
        Remove-HalfMadeWorktree $worktree $branch
        $null = Remove-AgentSession $card
        Fail "could not start the worker: $($_.Exception.Message)"
    }
}

# Restart a worker that stopped part-way (for example at a usage limit), keeping its conversation.
function Resume-Worker {
    $card = Get-CurrentCard
    $worktree = Get-WorkerWorktree $card
    if (-not (Test-WorkerExists $card)) { Fail "no worker named '$name' to resume (use wrangle.ps1 start)" }
    $running = Test-WorkerRunning $card
    if ($running) { Fail "'$name' is $running" }
    if (-not (Test-Path $worktree -PathType Container)) { Fail "no worktree at $worktree" }
    Write-Host "resume '$name' in $worktree"
    if ($DryRun) { return }
    Write-Host (Resume-Agent $card $worktree)
}

# Remove one finished worker: check it is safe, then the worktree, then the branch, then the session last.
function Remove-Worker {
    $card = Get-CurrentCard
    $branch = Get-WorkerBranch $card
    $worktree = Get-WorkerWorktree $card
    if (-not (Test-WorkerExists $card)) { Fail "no worker named '$name'" }
    $running = Test-WorkerRunning $card
    if ($running) { Fail "worker '$name' is $running; stop it first" }
    Assert-SafeToRemove $branch $worktree $card
    Write-Host "remove $worktree, branch $branch and the worker's session"
    if ($DryRun) { return }
    if (-not (Stop-IdleSessions $card)) { Fail "could not stop the session of '$name', so the worktree was left alone" }
    # Not an error: leave the worktree, branch and session as they are, and run done again later.
    if (-not (Remove-WorktreeAndBranch $worktree $branch)) { Write-Host "left in place: $worktree, its branch and the session; run done again later" -ForegroundColor Yellow; return }
    if (-not (Remove-AgentSession $card)) { exit 1 }
}

# Remove every finished worker, for every card. A worker goes only if it is not running, its branch is merged (see
# Get-MergeTarget), its card is Done and its worktree is clean (no uncommitted or untracked files, HEAD merged). Everything else is
# skipped and the reason printed.
function Clear-Workers {
    foreach ($card in Get-AllCards) {
        # Each card is checked against its own repo (the orchestrator's, unless the card names another).
        try { Set-CardRepo (Join-Path (Join-Path (Get-RepoRoot) (Get-Config).tasksDir) $card.File) }
        catch { Write-Host "skip   $($card.WorktreeName): $($_.Exception.Message)"; continue }
        $target = Get-MergeTarget
        $branch = Get-WorkerBranch $card
        $worktree = Get-WorkerWorktree $card
        $hasWorktree = Test-Path $worktree -PathType Container
        if (-not (Test-WorkerExists $card) -and -not $hasWorktree) { continue }

        $skip = Get-CleanSkipReason $card $branch $worktree $target (Test-WorkerRunning $card)
        if ($skip) { Write-Host "skip   $($card.WorktreeName): $skip"; continue }
        Write-Host "remove $($card.WorktreeName) (worktree $(if ($hasWorktree) { 'yes' } else { 'no' }))"
        if ($DryRun) { continue }

        if (-not (Stop-IdleSessions $card)) { Write-Host "skip   $($card.WorktreeName): its session would not stop, worktree left alone"; continue }
        if (-not (Remove-WorktreeAndBranch $worktree $branch)) { Write-Host "skip   $($card.WorktreeName): the worktree could not be removed, branch and session kept"; continue }
        if (-not (Remove-AgentSession $card)) { Write-Host "  could not remove the session of $($card.WorktreeName)" -ForegroundColor Yellow }
    }
}

# Sets up the repo and task for the verb, then runs it.
function Invoke-Verb {
    if ($Verb -eq 'clean') { Initialize-Repo }
    else {
        if (-not $Task) { Fail "$Verb needs a task id (CARD-40)" }
        Initialize-Task $Task
    }
    switch ($Verb) {
        'start'  { Start-Worker }
        'resume' { Resume-Worker }
        'clean'  { Clear-Workers }
        'done'   { Remove-Worker }
        'stop'   { Stop-Agent (Get-CurrentCard) }
        'logs'   { Show-AgentLogs (Get-CurrentCard) }
        'attach' { Open-AgentSession (Get-CurrentCard) }
    }
    exit 0
}

# The prompt is four pieces, one file each: KICKOFF.md (what every worker is told), then KICKOFF_CARD_LOCAL.md or
# KICKOFF_CARD_MULTI_REPO.md (where the card lives and how to update it: the two cases of enableMultiRepo), then
# KICKOFF_WORKFLOW_<workflowMode>.md for config.json 'workflowMode' (how far the worker goes and how it reports), then the repo's own
# KICKOFF_CUSTOM.md at the end if it has one. Each piece covers one choice, so they combine in any way.
$KickoffModes = 'MINIMAL', 'FULL_AUTO_LOCAL', 'NOREPORT'
function Get-KickoffTemplate {
    $mode = Get-ConfigValue (Get-Config) 'workflowMode'
    if ($KickoffModes -cnotcontains [string]$mode) { Fail "config.json 'workflowMode' must be one of $($KickoffModes -join ', '), not '$mode'" }
    $card = if (Test-ExternalRepo) { 'MULTI_REPO' } else { 'LOCAL' }
    $text = ''
    foreach ($file in 'KICKOFF', "KICKOFF_CARD_$card", "KICKOFF_WORKFLOW_$mode") { $text += Get-Content (Join-Path $KickoffDir "$file.md") -Raw }
    $custom = Join-Path (Get-OrcliteDir) 'KICKOFF_CUSTOM.md'
    if (Test-Path $custom) { $text += Get-Content $custom -Raw }
    $text
}

# Fill the placeholders in the prompt. $CodeReview and $ReportTo are the two phrases that differ between Claude and
# Codex; each launcher builds them. The first three, and <conventions-file> if the repo has that setting, must
# appear in KICKOFF.md. The other four are used only by some modes, so a mode may leave them out. A placeholder that
# is present but has no value fails, so a renamed placeholder can't silently produce a prompt with raw text in it.
function Get-Prompt([string]$Title, [string]$Id, [string]$TaskPath, [string]$Name, [string]$CodeReview, [string]$ReportTo) {
    $prompt = Get-KickoffTemplate
    $null = Get-Config   # fails early if config.json is missing or has no tasksDir

    $values = [ordered]@{
        '<task-id: title>'   = $Title
        '<task-id>'          = $Id
        '<task-file>'        = $TaskPath
        '<doc>'              = $Name
        '<code-review>'      = $CodeReview
        '<report-to>'        = $ReportTo
        '<main-branch>'      = Get-MainBranch
        '<orchestrator-root>' = Get-RepoRoot
        '<conventions-file>' = Get-ConventionsFile
    }
    $modeOnly = '<doc>', '<code-review>', '<report-to>', '<main-branch>', '<orchestrator-root>'
    foreach ($placeholder in $values.Keys) {
        $value = [string]$values[$placeholder]
        if (-not $prompt.Contains($placeholder)) {
            if ($value -and $placeholder -notin $modeOnly) { Fail "KICKOFF.md has no $placeholder" }
            continue
        }
        if (-not $value) { Fail "KICKOFF.md uses $placeholder but config.json has no value for it" }
        $prompt = $prompt.Replace($placeholder, $value)
    }
    $prompt
}


# The path of the task file as the worker sees it, relative to the repo root.
function Get-TaskPath {
    # A card in another repo is not under the worker's worktree, so the worker gets its full path.
    if (Test-ExternalRepo) { return $cardFile -replace '\\', '/' }
    (Join-Path (Get-Config).tasksDir (Split-Path $cardFile -Leaf)) -replace '\\', '/'
}

# The conventions file the worker follows: the repo's own entry in repos.json if it has one (multi-repo), else config.json 'conventionsFile'.
function Get-ConventionsFile {
    if ((Test-ExternalRepo) -and $script:target.ConventionsFile) { return $script:target.ConventionsFile }
    Get-ConfigValue (Get-Config) 'conventionsFile'
}

# The branch the worker merges into (config.json 'mainBranch', default main).
function Get-MainBranch {
    if ((Test-ExternalRepo) -and $script:target.MainBranch) { return $script:target.MainBranch }
    $main = Get-ConfigValue (Get-Config) 'mainBranch'
    if ($main) { $main } else { 'main' }
}

# The worker's worktree is made from the committed main branch, so a task that is untracked or edited but not committed
# (promoting a draft or editing a task leaves it that way) would be missing or stale there.
function Assert-TaskCommitted {
    # A card in another repo stays in the orchestrator checkout: the worker's worktree is made from the other repo.
    if (Test-ExternalRepo) { return }
    if (git -C $repo status --porcelain -- $cardFile) {
        Fail "the task file is untracked or has uncommitted changes: commit it first, because the worker's worktree is made from the committed main branch ($cardFile)"
    }
}

# Fetches origin/<main> and returns the ref a worker branch must be merged into: origin/<main>, or local <main> if
# the repo has no origin. Merged into origin/<main> also means pushed.
function Get-MergeTarget {
    $main = Get-MainBranch
    git -C $repo remote get-url origin *> $null
    if ($LASTEXITCODE -ne 0) { return $main }
    git -C $repo fetch -q origin $main
    if ($LASTEXITCODE -ne 0) { Fail "could not fetch origin/$main to check the merge" }
    "origin/$main"
}

function Test-Merged([string]$Branch, [string]$Target) {
    git -C $repo merge-base --is-ancestor $Branch $Target
    $LASTEXITCODE -eq 0
}

# `done` calls this before it deletes a worker's worktree and branch. Fails unless the worktree is clean (see
# Get-WorktreeBlocker), the branch is merged (see Get-MergeTarget) and the card is marked Done there.
function Assert-SafeToRemove([string]$Branch, [string]$Worktree, $Card) {
    $target = Get-MergeTarget
    $blocker = Get-WorktreeBlocker $Worktree $target
    if ($blocker) { Fail "${blocker}: $Worktree" }
    if (-not (Test-Merged $Branch $target)) { Fail "branch '$Branch' is not merged into $target" }
    if (-not (Test-CardDone $Card $target)) { Fail "the card is not marked Done on $target" }
}

# Sets $repo to the repo being worked on. `clean` uses it because it works on every card, not one.
function Initialize-Repo {
    try { $script:repo = Get-RepoRoot } catch { Fail $_.Exception.Message }
    $script:target = $null
}

# Every task, for `clean`. Session, worktree and branch are named after the padded id (card-040). Files that are not
# named "card-<N> - <title>.md" are ignored.
function Get-AllCards {
    foreach ($file in Get-ChildItem (Join-Path (Get-RepoRoot) (Get-Config).tasksDir) -Filter 'card-*.md' | Where-Object { $_.Name -match '^card-\d+ - ' } | Sort-Object Name) {
        $name = $file.Name -replace '^(card-\d+) - .*$', '$1'
        [pscustomobject]@{ Name = $name; WorktreeName = $name; File = $file.Name }
    }
}

# The task for the id given on the command line, in the same shape as Get-AllCards.
function Get-CurrentCard {
    [pscustomobject]@{ Name = $name; WorktreeName = $worktreeName; File = (Split-Path $cardFile -Leaf) }
}

# True if the task's status is Done on $Target (origin/<main>), where the worker's own commit puts it. A branch with no
# commits is trivially "merged", so merged alone does not mean finished.
function Test-CardDone($Card, [string]$Target) {
    # A card in another repo is updated by its worker in the orchestrator checkout (not pushed), so read it there.
    if (Test-ExternalRepo) {
        $file = Join-Path (Join-Path (Get-RepoRoot) (Get-Config).tasksDir) $Card.File
        return (Test-Path $file) -and [bool](Get-Frontmatter (Get-Content $file) | Where-Object { $_ -match '^status:\s*Done\s*$' })
    }
    $text = git -C $repo show "${Target}:$((Get-Config).tasksDir)/$($Card.File)" 2>$null
    if ($LASTEXITCODE -ne 0) { return $false }
    [bool](Get-Frontmatter $text | Where-Object { $_ -match '^status:\s*Done\s*$' })
}

# Sets $repo (the repo the card builds in: this one unless the card names another), $cardFile (the task file for CARD-40 / card-040 / 40), $name and
# $worktreeName. Session, worktree and branch are named after the padded id (card-040): short enough for the Windows
# 260-character path limit that node_modules would otherwise hit.
function Initialize-Task([string]$Task) {
    Initialize-Repo
    $script:cardFile = Resolve-TaskFile $Task (Get-Config)
    try { Set-CardRepo $cardFile } catch { Fail $_.Exception.Message }
    $script:name = (Split-Path $cardFile -Leaf) -replace '^(card-\d+) - .*$', '$1'
    $script:worktreeName = $name
}
