<#
.SYNOPSIS
    git-wt's command line and JSON, on top of git-wt.ps1. It only translates.
.DESCRIPTION
    Supports the three git-wt commands the launchers use. Anything else fails.
      switch <branch> --create --base <ref> --path <dir> [--no-cd] [--format json]
      list [--format json]
      remove <dir> [--foreground] [--no-delete-branch] [--format json]
    -C <folder> means "run as if started in <folder>" (the same as git -C). --config <file>, --config-set <x> and -y
    are accepted and ignored. --no-cd and --foreground are accepted and ignored too: the script never changes folder
    and always runs in the foreground. Prints JSON only.
.EXAMPLE
    git-wt-ps1-compat.ps1 -C . switch card-001 --create --base main --path ../repo-card-001 --format json
#>
#requires -Version 7.3
$ErrorActionPreference = 'Stop'
$core = Join-Path $PSScriptRoot 'git-wt.ps1'

# Split the arguments into the command words (switch, the branch or folder) and the --options.
$optionsWithValue = '-C', '--config', '--config-set', '--base', '--path', '--format'
$options = @{}
$words = @()
for ($i = 0; $i -lt $args.Count; $i++) {
    $arg = [string]$args[$i]
    if ($arg -in $optionsWithValue) { $options[$arg] = [string]$args[++$i] }
    elseif ($arg.StartsWith('-')) { $options[$arg] = $true }
    else { $words += $arg }
}
$command = $words[0]
$target = $words[1]

# What every call to the core script gets.
$coreArgs = @{}
if ($options['-C']) { $coreArgs.Repo = $options['-C'] }

switch ($command) {
    'switch' {
        if (-not $options['--create']) { throw 'switch: only --create is supported' }
        $coreArgs.Branch = $target
        $coreArgs.Path = $options['--path']
        if ($options['--base']) { $coreArgs.Base = $options['--base'] }
        $made = & $core Create @coreArgs
        [pscustomobject]@{ action = 'created'; branch = $made.Branch; path = $made.Path } | ConvertTo-Json -Compress
    }
    'list' {
        $items = foreach ($worktree in (& $core List @coreArgs)) {
            $item = [ordered]@{ worktree = [ordered]@{ path = $worktree.Path; main = $worktree.IsMain } }
            if ($worktree.Branch) { $item.branch = $worktree.Branch }
            $item.head = @{ sha = $worktree.Head }
            $item
        }
        [pscustomobject]@{ items = @($items) } | ConvertTo-Json -Depth 6 -Compress
    }
    'remove' {
        $coreArgs.Path = $target
        # git-wt deletes the branch unless told not to; the core keeps it unless told to.
        $coreArgs.DeleteBranch = -not $options['--no-delete-branch']
        $removed = & $core Remove @coreArgs
        [pscustomobject]@{ action = 'removed'; path = $removed.Path } | ConvertTo-Json -Compress
    }
    default { throw "unsupported command '$command' (supported: switch, list, remove)" }
}
