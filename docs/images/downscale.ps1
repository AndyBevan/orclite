<#
.SYNOPSIS
    Downscales a PNG to a given width, keeping the aspect ratio and transparency.
.EXAMPLE
    pwsh docs/images/downscale.ps1 -Path docs/images/orclite-can-transparent.png -Width 800
.EXAMPLE
    pwsh docs/images/downscale.ps1 -Path big.png -Width 400 -OutPath small.png
#>
param(
    [Parameter(Mandatory)][string]$Path,
    [int]$Width = 800,
    [string]$OutPath   # defaults to overwriting -Path
)

Add-Type -AssemblyName System.Drawing

$src = (Resolve-Path $Path).Path
if (-not $OutPath) { $OutPath = $src }
$OutPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutPath)

$img = [System.Drawing.Image]::FromFile($src)
try {
    if ($img.Width -le $Width) { Write-Host "Already $($img.Width)px wide, nothing to do."; return }
    $height = [int][math]::Round($img.Height * $Width / $img.Width)
    $bmp = New-Object System.Drawing.Bitmap $Width, $height, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.Clear([System.Drawing.Color]::Transparent)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.DrawImage($img, 0, 0, $Width, $height)
    $g.Dispose()
}
finally { $img.Dispose() }

# The source is released above so the output can overwrite it.
$bmp.Save($OutPath, [System.Drawing.Imaging.ImageFormat]::Png)
$bmp.Dispose()
Write-Host ("{0}: {1}x{2}, {3:N0} KB" -f $OutPath, $Width, $height, ((Get-Item $OutPath).Length / 1KB))
