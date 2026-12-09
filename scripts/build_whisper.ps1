# Build whisper.cpp for Windows and stage the runtime into assets/whisper/.
#
# The staged folder is flat: whisper-cli.exe loads whisper.dll and the ggml
# backends from its own directory, so the installer only has to copy files.
#
# Usage:
#   scripts\build_whisper.ps1
#   scripts\build_whisper.ps1 -Version v1.9.6 -Arch x64
param(
  [string]$Version = "v1.9.6",
  [string]$Arch = "x64"
)

$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")

$work = Join-Path ".build" "whisper"
$src = Join-Path $work "whisper.cpp-$Version-$Arch"
$build = Join-Path $src "build"

if (-not (Test-Path (Join-Path $src "CMakeLists.txt"))) {
  if (Test-Path $src) { Remove-Item -Recurse -Force $src }
  New-Item -ItemType Directory -Force -Path $work | Out-Null
  Write-Host "Fetching whisper.cpp $Version"
  git clone --depth 1 --branch $Version https://github.com/ggml-org/whisper.cpp $src
  if ($LASTEXITCODE -ne 0) { throw "git clone failed" }
}

# A cached build directory may come from a different runner image (VS 18 on
# windows-latest vs VS 17 on windows-2022) or another generator; CMake refuses
# to reuse it, so retry once with a clean directory instead of failing the job.
$configureArgs = @(
  "-S", $src, "-B", $build,
  "-DCMAKE_BUILD_TYPE=Release",
  "-DGGML_NATIVE=OFF",
  "-DWHISPER_BUILD_TESTS=OFF",
  "-DWHISPER_BUILD_SERVER=OFF",
  "-DWHISPER_BUILD_EXAMPLES=ON"
)

Write-Host "Building whisper.cpp $Version for Windows $Arch"
cmake @configureArgs
if ($LASTEXITCODE -ne 0 -and (Test-Path (Join-Path $build "CMakeCache.txt"))) {
  Write-Host "Configure failed with an existing cache; clearing $build and retrying"
  Remove-Item -Recurse -Force $build
  cmake @configureArgs
}
if ($LASTEXITCODE -ne 0) { throw "cmake configure failed" }

cmake --build $build --config Release --target whisper-cli
if ($LASTEXITCODE -ne 0) { throw "cmake build failed" }

# Visual Studio generators use a per-configuration subdirectory.
$bin = Join-Path $build "bin\Release"
if (-not (Test-Path $bin)) { $bin = Join-Path $build "bin" }
if (-not (Test-Path $bin)) { throw "build produced no bin directory" }

$out = Join-Path "assets" "whisper"
if (Test-Path $out) { Remove-Item -Recurse -Force $out }
New-Item -ItemType Directory -Force -Path $out | Out-Null

Copy-Item (Join-Path $bin "whisper-cli.exe") $out
Copy-Item (Join-Path $bin "whisper.dll") $out
Copy-Item (Join-Path $bin "ggml.dll") $out
Copy-Item (Join-Path $bin "ggml-base.dll") $out
# ggml picks the CPU backend for the host's instruction set at runtime, so all
# variants have to ship together.
Get-ChildItem (Join-Path $bin "ggml-cpu-*.dll") | Copy-Item -Destination $out

$license = Join-Path $src "LICENSE"
if (Test-Path $license) { Copy-Item $license (Join-Path $out "WHISPER-LICENSE.txt") }
Set-Content -Path (Join-Path $out "VERSION.txt") -Value $Version -NoNewline

Write-Host "Staged into $out`:"
Get-ChildItem $out | ForEach-Object { "  {0}  {1:N0} KB" -f $_.Name, ($_.Length / 1KB) }
