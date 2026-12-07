# Build a Windows x64 installer with Inno Setup.
#
# Usage:
#   pwsh ./scripts/package_windows_installer.ps1
#   pwsh ./scripts/package_windows_installer.ps1 -SkipBuild
#
# Requires Flutter, Python (Miniforge/conda or python on PATH) and Inno Setup 6.
# Set ISCC to the compiler path if it is not installed in the default location.

[CmdletBinding()]
param(
    [string]$Version = "",
    [switch]$SkipBuild
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

if (-not $Version) {
    $line = Select-String -Path "pubspec.yaml" -Pattern "^version:\s*([0-9]+\.[0-9]+\.[0-9]+)" | Select-Object -First 1
    if (-not $line) {
        throw "Cannot read version from pubspec.yaml"
    }
    $Version = $line.Matches[0].Groups[1].Value
}

if (-not $SkipBuild) {
    if (-not (Test-Path "assets/engine/opennote-engine.exe")) {
        $python = Get-Command python -ErrorAction SilentlyContinue
        if ($python) {
            & $python.Source "$PSScriptRoot\build_engine.py"
        } else {
            $py = Get-Command py -ErrorAction SilentlyContinue
            if (-not $py) {
                throw "Python is required to build the engine. Run from a Miniforge Prompt or add Python to PATH."
            }
            & $py.Source -3 "$PSScriptRoot\build_engine.py"
        }
        if ($LASTEXITCODE -ne 0) {
            throw "Engine build failed"
        }
    }

    & flutter pub get
    if ($LASTEXITCODE -ne 0) {
        throw "flutter pub get failed"
    }
    & flutter build windows --release
    if ($LASTEXITCODE -ne 0) {
        throw "flutter build windows failed"
    }
}

$appExe = "build/windows/x64/runner/Release/open_note.exe"
if (-not (Test-Path $appExe)) {
    throw "Missing Windows build: $appExe"
}

$isccCandidates = @()
if ($env:ISCC) {
    $isccCandidates += $env:ISCC
}
$isccCandidates += @(
    (Join-Path ${env:ProgramFiles(x86)} "Inno Setup 6\ISCC.exe"),
    (Join-Path $env:ProgramFiles "Inno Setup 6\ISCC.exe")
)
$iscc = $isccCandidates | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if (-not $iscc) {
    $cmd = Get-Command iscc.exe -ErrorAction SilentlyContinue
    if ($cmd) {
        $iscc = $cmd.Source
    }
}
if (-not $iscc) {
    throw "Inno Setup 6 compiler not found. Install it or set ISCC."
}

$setupIcon = "windows\installer\setup_icon.ico"
if (-not (Test-Path $setupIcon)) {
    throw "Missing Windows installer icon: $setupIcon"
}

$isccArgs = @("/DMyAppVersion=$Version")
$licensePath = Join-Path $Root "build_assets\license.rtf"
if (Test-Path $licensePath) {
    $isccArgs += "/DLicensePath=$licensePath"
}

& $iscc @isccArgs "windows\installer\OpenNote.iss"
if ($LASTEXITCODE -ne 0) {
    throw "Inno Setup compilation failed"
}

$output = "dist/OpenNote-v$Version-windows_x86_64_setup.exe"
if (-not (Test-Path $output)) {
    throw "Installer was not created: $output"
}
Write-Host "Built $output"
