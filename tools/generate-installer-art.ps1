param(
    [Parameter(Mandatory = $true)]
    [string]$IconPath,
    [Parameter(Mandatory = $true)]
    [string]$OutputDir
)

Add-Type -AssemblyName System.Drawing

if (-not (Test-Path $OutputDir)) {
    New-Item -ItemType Directory -Path $OutputDir | Out-Null
}

$bannerPath = Join-Path $OutputDir 'PlankeptBanner.bmp'
$dialogPath = Join-Path $OutputDir 'PlankeptDialog.bmp'

$accent = [System.Drawing.Color]::FromArgb(249, 115, 22)
$bg = [System.Drawing.Color]::FromArgb(17, 24, 39)
$panel = [System.Drawing.Color]::FromArgb(24, 36, 52)
$text = [System.Drawing.Color]::FromArgb(245, 245, 245)
$muted = [System.Drawing.Color]::FromArgb(180, 191, 205)

$icon = $null
if (Test-Path $IconPath) {
    $icon = New-Object System.Drawing.Icon($IconPath, 64, 64)
}

function New-SolidBrush($color) {
    return New-Object System.Drawing.SolidBrush($color)
}

function Save-Bitmap($path, $width, $height, [scriptblock]$draw) {
    $bitmap = New-Object System.Drawing.Bitmap($width, $height)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $graphics.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
        & $draw $graphics
        $bitmap.Save($path, [System.Drawing.Imaging.ImageFormat]::Bmp)
    }
    finally {
        $graphics.Dispose()
        $bitmap.Dispose()
    }
}

Save-Bitmap $bannerPath 493 58 {
    param($graphics)
    $graphics.Clear($bg)
    $accentBrush = New-SolidBrush $accent
    $graphics.FillRectangle($accentBrush, 0, 0, 10, 58)
    $accentBrush.Dispose()

    if ($icon) {
        $graphics.DrawIcon($icon, 18, 9)
    }

    $titleFont = New-Object System.Drawing.Font('Segoe UI Semibold', 20, [System.Drawing.FontStyle]::Regular)
    $textBrush = New-SolidBrush $text
    $graphics.DrawString('PlanKept', $titleFont, $textBrush, 72, 12)
    $titleFont.Dispose()
    $textBrush.Dispose()
}

Save-Bitmap $dialogPath 493 312 {
    param($graphics)
    $graphics.Clear($bg)

    $leftBrush = New-SolidBrush $panel
    $graphics.FillRectangle($leftBrush, 0, 0, 164, 312)
    $leftBrush.Dispose()

    $accentBrush = New-SolidBrush $accent
    $graphics.FillRectangle($accentBrush, 0, 0, 8, 312)
    $accentBrush.Dispose()

    if ($icon) {
        $graphics.DrawIcon($icon, 42, 34)
    }

    $titleBrush = New-SolidBrush $text
    $mutedBrush = New-SolidBrush $muted
    $titleFont = New-Object System.Drawing.Font('Segoe UI Semibold', 22, [System.Drawing.FontStyle]::Regular)
    $subtitleFont = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Regular)
    $bodyFont = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Regular)

    $graphics.DrawString('PlanKept', $titleFont, $titleBrush, 24, 118)
    $graphics.DrawString('Fast local plan-set optimization', $subtitleFont, $mutedBrush, 26, 152)
    $graphics.DrawString('Install the desktop app for watermarking, JPG export, and direct local processing.', $bodyFont, $titleBrush, 192, 96)
    $graphics.DrawString('Nothing is uploaded. Your files stay on your machine.', $bodyFont, $mutedBrush, 192, 138)

    $titleBrush.Dispose()
    $mutedBrush.Dispose()
    $titleFont.Dispose()
    $subtitleFont.Dispose()
    $bodyFont.Dispose()
}

if ($icon) {
    $icon.Dispose()
}