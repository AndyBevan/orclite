#!/usr/bin/env bash
# Runs once in a new worker worktree, before the worker starts. Put the repo's own worktree setup here.
#
# Runs with the new worktree as the current folder, and takes no arguments. It is called by git-wt.sh (the git-scripts manager),
# or by Worktrunk's pre-start hook (.config/wt.toml) when the worktrunk manager is used. A nonzero exit fails
# the start. The two blocks below are examples, commented out because most repos need neither. Uncomment and edit
# what you need.
set -euo pipefail

# Examples only, for an app that needs a local .env file and an install step. Uncomment what your repo needs.

# A. Copy a local file (not in git) from the main checkout.
# worktree=$(pwd)
# main_checkout=$(git worktree list --porcelain | head -n 1 | sed 's/^worktree //')
# cp "$main_checkout/.env" "$worktree/.env"

# B. Install dependencies.
# ./install.sh
