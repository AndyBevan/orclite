<#
.SYNOPSIS
    Creates a card (a Backlog.md task) from card-template.md.

.DESCRIPTION
    Backlog.md does the numbering (DRAFT-NNN for a draft, CARD-NNN for a task) and the file name. A card is created active
    by default; pass -Draft to create a draft the user promotes later. This script supplies the
    description layout and the repo's flags. Run it from anywhere; it works on the repo it lives in.

.EXAMPLE
    pwsh .claude/skills/card-new/card-new.ps1 -Title "Add retry to scan runs" -Description $text `
        -Ac "A failed scan is retried once" -Model haiku -Dep CARD-040
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Title,
    [string]$Type = 'card',
    # Markdown: Intent, Scope, Open Questions. Defaults to the template, whose guidance text must then be replaced.
    [string]$Description = (Get-Content (Join-Path $PSScriptRoot 'card-template.md') -Raw -ErrorAction Stop),
    [string[]]$Ac,
    [string]$Model,
    [string[]]$Dep,
    # Create as a draft (DRAFT-NNN in backlog/drafts/) instead of an active card. Only when the user asks for a draft.
    [switch]$Draft,
    [string]$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../../..')).Path
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandArgumentPassing = 'Standard'
Set-Location $RepoRoot

$cli = 'task', 'create', $Title, '--type', $Type, '-d', $Description
foreach ($a in $Ac) { $cli += '--ac', $a }
foreach ($d in $Dep) { $cli += '--dep', $d }
if ($Draft) { $cli += '--draft' }
if ($Model) { $cli += '-l', "model-$Model" }

backlog @cli
