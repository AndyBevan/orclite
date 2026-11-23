# Dot-source it, do not run it.
#
# A deliberately minimal, hand-rolled reader for SKILL.md frontmatter. This is a design choice: it keeps the release
# tooling free of a YAML module dependency. It is not a YAML parser. It understands only:
#   - top-level single-line `key: value` pairs, with optional '...' or "..." quotes around the value
#   - `version:` indented under `metadata:`, returned as 'metadata.version'
# Anything else is ignored, except block scalars (`key: >` or `key: |`), which would be misread as the literal
# character, so they throw instead. If the skills ever need more of YAML than this, replace this file with a real
# parser (for example the powershell-yaml module) rather than growing it.

# Unquote a frontmatter value.
function ConvertFrom-Scalar([string]$Value) {
    $v = $Value.Trim()
    if ($v -match '^"(.*)"$' -or $v -match "^'(.*)'$") { $v = $Matches[1] }
    $v.Trim()
}

# The frontmatter of a markdown file (the lines between the first two --- lines) as a hashtable. Returns $null when the
# file has no frontmatter. Throws on a block scalar.
function Get-Frontmatter([string]$Path) {
    $lines = @(Get-Content $Path)
    if ($lines.Count -lt 2 -or $lines[0].TrimEnd() -ne '---') { return $null }
    $end = 1..($lines.Count - 1) | Where-Object { $lines[$_].TrimEnd() -eq '---' } | Select-Object -First 1
    if (-not $end) { return $null }

    $fm = @{}; $inMeta = $false
    foreach ($line in @(if ($end -gt 1) { $lines[1..($end - 1)] })) {
        if ($line -match '^(\w[\w-]*):\s*(.*)$') {
            $key = $Matches[1]; $value = $Matches[2].Trim()
            if ($value -match '^[>|][+-]?\d*$') { throw "'$key' uses a block scalar ($value), which this reader does not support; put the value on one line" }
            $inMeta = $key -eq 'metadata'
            $fm[$key] = ConvertFrom-Scalar $value
        }
        elseif ($inMeta -and $line -match '^\s+version:\s*(.*)$') { $fm['metadata.version'] = ConvertFrom-Scalar $Matches[1] }
    }
    $fm
}
