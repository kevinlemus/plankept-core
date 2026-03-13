# PowerShell script to create Windows installer/executable using jpackage
# Run this after building backend jar and frontend assets.

param(
    [string]$backendJar = "backend\target\plankept-backend-0.1.0-SNAPSHOT.jar",
    [string]$appName = "PlanKept",
    [string]$mainClass = "com.plankept.App",
    [string]$appVersion = "1.0.2",
    [string]$outputDir = "dist",
    [string]$icon = "" # path to .ico file if available
)

# ensure we run relative to the script location (workspace root)
$scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Definition
Set-Location $scriptRoot

# if no icon specified, use the backend resource plankept.ico
$defaultIcon = Join-Path $scriptRoot "backend\src\main\resources\plankept.ico"
if (-not $icon -and (Test-Path $defaultIcon)) {
    Write-Host "Using default application icon: $defaultIcon"
    $icon = $defaultIcon
}

# ensure output exists
if (-not (Test-Path $outputDir)) { New-Item -ItemType Directory -Path $outputDir | Out-Null }

# align Maven with the active Java runtime so Java 21 projects build correctly.
$javaHomeCandidate = (& java -XshowSettings:properties -version 2>&1 |
    Select-String 'java\.home = ' |
    Select-Object -First 1).ToString()
if ($javaHomeCandidate) {
    $javaHomeCandidate = ($javaHomeCandidate -split '=')[1].Trim()
    if (Test-Path (Join-Path $javaHomeCandidate 'bin\javac.exe')) {
        Write-Host "Using JAVA_HOME from active Java runtime: $javaHomeCandidate"
        $env:JAVA_HOME = $javaHomeCandidate
        $env:Path = "$($env:JAVA_HOME)\bin;$env:Path"
    }
}

# copy frontend build (browser subfolder) into backend resources for embedding
$buildDir = "frontend\dist\frontend\browser"
$resourceDir = "backend\src\main\resources\frontend"
if (Test-Path $buildDir) {
    Write-Host "Copying frontend browser files into backend resources..."
    Remove-Item -Recurse -Force $resourceDir -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Path $resourceDir | Out-Null
    Copy-Item -Recurse -Path (Join-Path $buildDir "*") -Destination $resourceDir
    # rebuild backend jar so that the new resources are baked in
    Write-Host "Rebuilding backend jar with embedded frontend..."
    Push-Location backend
    mvn -q package
    $mvnExit = $LASTEXITCODE
    Pop-Location
    if ($mvnExit -ne 0) {
        Write-Error "Backend packaging failed with exit code $mvnExit"
        exit $mvnExit
    }
} else {
    Write-Host "Warning: frontend build directory $buildDir not found; static UI may be missing in package"
}

if (-not (Test-Path $backendJar)) {
    Write-Error "Expected backend jar not found at $backendJar"
    exit 1
}

# if a local extracted app image exists in the workspace, keep its frontend
# files in sync too so local test launches do not serve stale assets.
$extractFrontendDir = Join-Path $scriptRoot (Join-Path 'extract' "$appName\app\classes\frontend")
$targetFrontendDir = Join-Path $scriptRoot 'backend\target\classes\frontend'
if ((Test-Path $extractFrontendDir) -and (Test-Path $targetFrontendDir)) {
    Write-Host "Syncing extracted local app frontend copy..."
    Remove-Item -Recurse -Force $extractFrontendDir -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Path $extractFrontendDir | Out-Null
    Copy-Item -Recurse -Path (Join-Path $targetFrontendDir '*') -Destination $extractFrontendDir
}

$wixResourceDir = Join-Path $scriptRoot 'installer-resources\windows'
$installerArtScript = Join-Path $scriptRoot 'tools\generate-installer-art.ps1'
if ((Test-Path $wixResourceDir) -and (Test-Path $installerArtScript) -and $icon) {
    Write-Host "Generating branded installer artwork..."
    & $installerArtScript -IconPath $icon -OutputDir $wixResourceDir
}

# jPackage command
# Determine package type based on WiX availability. We prefer the MSI package
# for distribution because it has been the least disruptive flow here.
$types = @('app-image')
$wixCmd = Get-Command candle.exe -ErrorAction SilentlyContinue
if (-not $wixCmd) {
    Write-Host "WiX not found on PATH; attempting to download portable WiX binaries..."
    $wixDir = Join-Path $scriptRoot 'tools\wix'
    if (-not (Test-Path $wixDir)) {
        New-Item -ItemType Directory -Path $wixDir | Out-Null
    }
    $wixZip = Join-Path $wixDir 'wix.zip'
    if (-not (Test-Path $wixZip)) {
        $wixUrl = 'https://github.com/wixtoolset/wix3/releases/download/wix3112rtm/wix311-binaries.zip'
        Write-Host "Downloading WiX binaries from $wixUrl"
        Invoke-WebRequest -Uri $wixUrl -OutFile $wixZip -UseBasicParsing
        Expand-Archive -Path $wixZip -DestinationPath $wixDir -Force
    }
    # add the directory containing candle.exe to PATH for this session
    $candidateDirs = @(
        (Join-Path $wixDir 'bin'),
        $wixDir
    )
    foreach ($d in $candidateDirs) {
        if (Test-Path (Join-Path $d 'candle.exe')) {
            Write-Host "Adding WiX path $d to PATH"
            $env:Path = "$env:Path;$d"
            break
        }
    }
    $wixCmd = Get-Command candle.exe -ErrorAction SilentlyContinue
}
if ($wixCmd) {
    Write-Host "WiX toolset available; creating MSI installer"
    $types = @('msi')
} else {
    Write-Host "WiX not available; generating app-image bundle instead"
}
# modules to include in the runtime (shrink via jlink)
$modules = 'java.base,java.desktop,java.logging,java.sql,java.xml'
# jlink options to reduce size
$jlinkOpts = @('--strip-debug','--compress=2','--no-header-files','--no-man-pages')

$jexit = 0
foreach ($type in $types) {
    $cmd = @(
        '--type', $type,
        '--input', (Split-Path $backendJar),
        '--name', $appName,
        '--app-version', $appVersion,
        '--main-jar', (Split-Path $backendJar -Leaf),
        '--main-class', $mainClass,
        '--java-options', '-Xmx512m',
        '--add-modules', $modules,
        '--jlink-options', $jlinkOpts[0],
        '--jlink-options', $jlinkOpts[1],
        '--jlink-options', $jlinkOpts[2],
        '--jlink-options', $jlinkOpts[3],
        '--dest', $outputDir
    )

    if ($type -ne 'app-image') {
        $cmd += @(
            '--install-dir', $appName,
            '--win-dir-chooser',
            '--win-menu',
            '--win-menu-group', 'PlanKept',
            '--win-shortcut',
            '--win-shortcut-prompt',
            '--vendor', 'PlanKept'
        )

        if (Test-Path $wixResourceDir) {
            $cmd += @('--resource-dir', $wixResourceDir)
        }
    }

    if ($icon) { $cmd += '--icon'; $cmd += $icon }

    Write-Host "Running jpackage: jpackage" ($cmd -join ' ')
    & jpackage @cmd
    if ($LASTEXITCODE -ne 0) {
        $jexit = $LASTEXITCODE
        break
    }
}

# if we produced an installer copy the MSI artifact into the landing site for
# local testing and download.
if ($types -notcontains 'app-image') {
    $pkg = Get-ChildItem -Path $outputDir -Filter "$appName-$appVersion*.msi" -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1
    if ($pkg) {
        $landingPub = Join-Path $scriptRoot 'landing\public'
        if (Test-Path $landingPub) {
            Write-Host "Copying installer to landing public folder: $pkg -> $landingPub"
            Get-ChildItem -Path $landingPub -Filter "$appName-*.msi" -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
            Get-ChildItem -Path $landingPub -Filter "$appName-*.exe" -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
            Copy-Item -Force $pkg.FullName -Destination $landingPub
        }
        $landingAssets = Join-Path $scriptRoot 'landing\src\assets'
        if (Test-Path $landingAssets) {
            Write-Host "Copying installer to landing src/assets: $pkg -> $landingAssets"
            Get-ChildItem -Path $landingAssets -Filter "$appName-*.msi" -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
            Get-ChildItem -Path $landingAssets -Filter "$appName-*.exe" -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
            Copy-Item -Force $pkg.FullName -Destination $landingAssets
        }
    }
}

# if we produced an app-image bundle, the generated launcher is the stock
# Java executable and jpackage will ignore the --icon flag. for users who
# don't have WiX installed we can patch the icon afterwards using a small
# helper (rcedit) downloaded from GitHub.
if ($types -contains 'app-image' -and $icon) {
    # the executable jpackage creates for an app-image lives under "$outputDir\$appName\$appName.exe"
    $exePath = Join-Path (Join-Path $outputDir $appName) ($appName + '.exe')
    if (Test-Path $exePath) {
        Write-Host "jpackage created app-image at $exePath"
        # fetch rcedit if we haven't already
        $rceditDir = Join-Path $scriptRoot 'tools'
        $rceditExe = Join-Path $rceditDir 'rcedit-x64.exe'
        if (-not (Test-Path $rceditExe)) {
            Write-Host "Downloading rcedit utility for icon patching..."
            New-Item -ItemType Directory -Force -Path $rceditDir | Out-Null
            $rceditUrl = 'https://github.com/electron/rcedit/releases/download/v1.1.1/rcedit-x64.exe'
            Invoke-WebRequest -Uri $rceditUrl -OutFile $rceditExe -UseBasicParsing
        }
        Write-Host "Patching icon on $exePath using $rceditExe"
        & $rceditExe $exePath --set-icon $icon
        if ($LASTEXITCODE -ne 0) {
            Write-Host "Warning: icon patching failed (exit code $LASTEXITCODE)"
            Write-Host "This usually happens when the launcher is digitally signed (as app-image executables are),"
            Write-Host "which prevents post‑build modifications. Installing WiX and producing an MSI/EXE is the"
            Write-Host "reliable way to get a custom icon, otherwise you'll need to patch the file manually"
            Write-Host "before signing or use the installer tools directly."
        } else {
            Write-Host "Icon successfully applied to $exePath"
        }
    } else {
        Write-Host "Warning: expected app-image executable not found at $exePath"
    }
}

exit $jexit
