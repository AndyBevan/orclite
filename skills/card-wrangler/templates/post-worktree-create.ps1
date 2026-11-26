<#
.SYNOPSIS
    Runs once in a new worker worktree, before the worker starts. Put the repo's own worktree setup here.
.DESCRIPTION
    Runs with the new worktree as the current folder, and takes no arguments. It is called by git-wt.ps1 (the git-scripts manager),
    or by Worktrunk's pre-start hook (.config/wt.toml) when the worktrunk manager is used. A nonzero exit fails
    the start. The two lines below are examples, commented out because most repos need neither. Uncomment and edit
    what you need.
#>
$ErrorActionPreference = 'Stop'

# Examples only, for an app that needs a local .env file and an install step. Uncomment what your repo needs.

# A. Copy a local file (not in git) from the main checkout.
# $Worktree = (Get-Location).Path
# $MainCheckout = (git worktree list --porcelain | Select-Object -First 1) -replace '^worktree ', ''
# Copy-Item (Join-Path $MainCheckout '.env') $Worktree

# B. Install dependencies.
# pwsh ./install.ps1
# if ($LASTEXITCODE -ne 0) { throw 'install.ps1 failed' }
