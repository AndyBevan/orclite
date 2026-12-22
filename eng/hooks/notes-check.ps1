<#
.SYNOPSIS
    Refuse a push to main that adds no release note file under .changes/. Run by the pre-push hook beside it.
.DESCRIPTION
    Reads git's pre-push lines from stdin. Each merge commit being pushed to main must add a .changes/*.md file, and so
    must the commits made directly on main, taken together. "Release vX.Y.Z" commits need none, and the notes they move
    do not count.
#>
#requires -Version 7.3
$ErrorActionPreference = 'Stop'
$ReleaseSubject = '^Release v\d+\.\d+\.\d+$'

# True if the diff adds a note. A moved note is a rename (-M), not an addition.
function Test-AddsNote([string]$Range) { [bool](git diff -M --diff-filter=A --name-only $Range -- '.changes/*.md') }

function Deny([string]$What, [string]$Hint) {
    Write-Host "Push to main refused: no release note in $What."
    Write-Host 'Add .changes/unreleased/<card-or-branch>.md with a line or two saying what changed, and commit it.'
    if ($Hint) { Write-Host $Hint }
    exit 1
}

foreach ($line in [Console]::In.ReadToEnd() -split "`n" | Where-Object { $_.Trim() }) {
    $null, $localSha, $remoteRef, $remoteSha = $line.Trim() -split ' '
    # Only updates of an existing main: not tags, other branches, deletes or the first push.
    if ($remoteRef -ne 'refs/heads/main' -or $localSha -match '^0+$' -or $remoteSha -match '^0+$') { continue }

    $range = "$remoteSha..$localSha"
    $merges = @(git rev-list --first-parent --merges $range)
    if ($LASTEXITCODE -ne 0) { throw "Cannot read $range. Pull first." }

    foreach ($merge in $merges) {
        $unit = "$merge^1..$merge"
        if (-not (@(git log --no-merges --format=%s $unit) -notmatch $ReleaseSubject)) { continue }
        if (-not (Test-AddsNote $unit)) {
            Deny "merge $merge" "Commit it on the branch, undo the merge (git reset --keep $merge^1, which also removes every commit made after it), then merge again."
        }
    }

    $direct = @(git rev-list --first-parent --no-merges $range | Where-Object { (git log -1 --format=%s $_) -notmatch $ReleaseSubject })
    if ($direct -and -not ($direct | Where-Object { Test-AddsNote "$_^..$_" })) { Deny "the commits made directly on main ($($direct.Count))" }
}
