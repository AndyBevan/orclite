<#
.SYNOPSIS
    Runs the README's "paste this into an agent" setup prompt in a scratch repo with a real `claude -p`, then checks the result.

.DESCRIPTION
    Not part of the Pester suite (it is not named *.Tests.ps1): it calls a real model, so it costs AI credits (-Model haiku by
    default, the cheapest check that the prompt is clear). Run it on purpose, for example before a release or after editing the
    prompt.

    It takes the prompt between the `<!-- setup-prompt:start -->` and `<!-- setup-prompt:end -->` markers in README.md, adds canned answers to the questions the prompt asks (Claude
    Code, AGENTS.md, MINIMAL, no worktree setup) and runs it in a new scratch repo. Note that the prompt installs the skills
    from GitHub (AndyBevan/orchestrator-lite, the pushed main branch), not from this checkout, so this checks the published
    kit and not unpushed changes.

    Checks: the three skills are in .claude/skills and there is no .agents copy, setup-repo ran (backlog/config.yml), both hooks
    are in .orchestrator/hooks, and .orchestrator/config.json has the answers. Prints one line per check and exits 1 if any
    failed. The scratch repo is deleted at the end unless -Keep is given.

    -SshKey is for while the GitHub repo is private: the clone is switched to SSH for this process only, through environment
    variables (no git config is changed).

.EXAMPLE
    pwsh test/integration/setup-prompt-with-real-claude.ps1 -Root C:\scratch
    pwsh test/integration/setup-prompt-with-real-claude.ps1 -Root C:\scratch -Keep -SshKey ~/.ssh/id_ed25519
#>
#requires -Version 7.3
param(
    # A folder for the scratch run (a new prompt-<time> folder is made inside it).
    [Parameter(Mandatory)][string]$Root,
    [string]$Readme = (Join-Path $PSScriptRoot '../../README.md'),
    [string]$Model = 'haiku',
    # Path to an SSH key, only needed while the GitHub repo is private.
    [string]$SshKey,
    [switch]$Keep
)
$ErrorActionPreference = 'Stop'
$scratch = Join-Path $Root "prompt-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
$repo = Join-Path $scratch 'repo'
New-Item -ItemType Directory $repo -Force | Out-Null

git -C $repo init -q -b main
[IO.File]::WriteAllText((Join-Path $repo 'AGENTS.md'), "# Rules`nBe careful.`n")
git -C $repo add -A
git -C $repo commit -q -m init

# The prompt is the ````text block between the setup-prompt markers in the README.
$text = Get-Content $Readme -Raw
if ($text -notmatch '(?s)<!-- setup-prompt:start -->\s*````text\r?\n(.*?)\r?\n````\s*<!-- setup-prompt:end -->') { throw 'no setup prompt found between the setup-prompt markers in the README' }
$prompt = $Matches[1] + @"


Answers to your questions, so do not ask me: I use Claude Code. The conventions file is AGENTS.md. The mode is MINIMAL. A new worktree needs no setup.
"@
Set-Content (Join-Path $scratch 'prompt.txt') $prompt

$env:GIT_TERMINAL_PROMPT = '0'
if ($SshKey) {
    $env:GIT_SSH_COMMAND = "ssh -i $(($SshKey -replace '^~', $HOME) -replace '\\', '/') -F /dev/null"
    $env:GIT_CONFIG_COUNT = '1'
    $env:GIT_CONFIG_KEY_0 = 'url.git@github.com:.insteadOf'
    $env:GIT_CONFIG_VALUE_0 = 'https://github.com/'
}

Push-Location $repo
try { $out = $prompt | claude -p --model $Model --allowedTools 'Bash(npx *)' 'Bash(pwsh *)' 'Bash(ls *)' 'Bash(cat *)' 'Bash(git *)' 'Read' 'Edit' 'Write' 2>&1 | Out-String }
finally { Pop-Location }
Set-Content (Join-Path $scratch 'agent-output.txt') $out
Write-Host "---- agent said ----`n$out`n--------------------"

$cfgPath = Join-Path $repo '.orchestrator/config.json'
$cfg = if (Test-Path $cfgPath) { Get-Content $cfgPath -Raw | ConvertFrom-Json }
$results = [ordered]@{
    'skills in .claude/skills'     = (Test-Path "$repo/.claude/skills/slicemaster/SKILL.md") -and (Test-Path "$repo/.claude/skills/card-new/SKILL.md") -and (Test-Path "$repo/.claude/skills/backlog/SKILL.md")
    'no .agents copy'              = -not (Test-Path "$repo/.agents")
    'setup-repo ran (config.yml)'  = Test-Path "$repo/backlog/config.yml"
    'hooks in .orchestrator/hooks' = (Test-Path "$repo/.orchestrator/hooks/post-worktree-create.ps1") -and (Test-Path "$repo/.orchestrator/hooks/pre-push-check.ps1")
    'no hooks left in the root'    = -not (Test-Path "$repo/.orchestrator/post-worktree-create.ps1")
    'conventionsFile = AGENTS.md'  = [bool]($cfg -and $cfg.conventionsFile -eq 'AGENTS.md')
    'mode = MINIMAL'               = [bool]($cfg -and $cfg.mode -eq 'MINIMAL')
}

$failed = 0
foreach ($name in $results.Keys) {
    if ($results[$name]) { Write-Host "PASS $name" -ForegroundColor Green } else { Write-Host "FAIL $name" -ForegroundColor Red; $failed++ }
}
if ($Keep -or $failed) { Write-Host "Scratch run kept at $scratch" } else { Remove-Item $scratch -Recurse -Force }
exit $(if ($failed) { 1 } else { 0 })
