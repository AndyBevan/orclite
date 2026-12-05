# Makes a throwaway git repo (one empty commit on main, a test identity, no signing) at -Path, for tests and one-off checks.
# Usage: pwsh test/new-scratch-repo.ps1 -Path <new folder>      Prints the repo path. Fails if the folder already exists.
param([Parameter(Mandatory)][string]$Path)

$ErrorActionPreference = 'Stop'
if (Test-Path $Path) { throw "$Path already exists" }
New-Item -ItemType Directory $Path | Out-Null
$Path = (Resolve-Path $Path).Path
$PSNativeCommandUseErrorActionPreference = $true
git -C $Path init -q -b main
git -C $Path config user.name 'scratch'
git -C $Path config user.email 'scratch@example.invalid'
git -C $Path config commit.gpgsign false
git -C $Path config core.autocrlf false
git -C $Path commit -q --allow-empty -m init
$Path
