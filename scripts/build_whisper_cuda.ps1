# Build the optional CUDA whisper.cpp pack for Windows.
#
# The pack is published as a separate release asset. It is deliberately not
# part of the installer: the CUDA runtime DLLs alone are hundreds of megabytes
# and are only useful on machines with a recent NVIDIA driver.
#
# Usage:
#   scripts\build_whisper_cuda.ps1
#   scripts\build_whisper_cuda.ps1 -Version v1.9.6
param(
  [string]$Version = "v1.9.6"
)

$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")

if (-not $env:CUDA_PATH) {
  throw "CUDA_PATH is not set. Install the CUDA toolkit before building the CUDA pack."
}

$pubspec = Get-Content pubspec.yaml -Raw
if ($pubspec -notmatch '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+') {
  throw "Cannot read the app version from pubspec.yaml"
}
$appVersion = $Matches[1]

$work = Join-Path ".build" "whisper-cuda"
$src = Join-Path $work "whisper.cpp-$Version-cuda"
$build = Join-Path $src "build"

if (-not (Test-Path (Join-Path $src "CMakeLists.txt"))) {
  if (Test-Path $src) { Remove-Item -Recurse -Force $src }
  New-Item -ItemType Directory -Force -Path $work | Out-Null
  Write-Host "Fetching whisper.cpp $Version"
  git clone --depth 1 --branch $Version https://github.com/ggml-org/whisper.cpp $src
  if ($LASTEXITCODE -ne 0) { throw "git clone failed" }
}

Write-Host "Building whisper.cpp $Version with CUDA (CUDA_PATH=$env:CUDA_PATH)"
cmake -S $src -B $build `
  -DCMAKE_BUILD_TYPE=Release `
  -DGGML_NATIVE=OFF `
  -DGGML_CUDA=ON `
  -DCMAKE_CUDA_ARCHITECTURES="61;75;86;89" `
  -DWHISPER_BUILD_TESTS=OFF `
  -DWHISPER_BUILD_SERVER=OFF `
  -DWHISPER_BUILD_EXAMPLES=ON
if ($LASTEXITCODE -ne 0) { throw "cmake configure failed" }

cmake --build $build --config Release --target whisper-cli
if ($LASTEXITCODE -ne 0) { throw "cmake build failed" }

$bin = Join-Path $build "bin\Release"
if (-not (Test-Path $bin)) { $bin = Join-Path $build "bin" }
if (-not (Test-Path $bin)) { throw "build produced no bin directory" }

$pack = Join-Path $work "pack"
if (Test-Path $pack) { Remove-Item -Recurse -Force $pack }
New-Item -ItemType Directory -Force -Path $pack | Out-Null

Copy-Item (Join-Path $bin "whisper-cli.exe") $pack
Copy-Item (Join-Path $bin "whisper.dll") $pack
Get-ChildItem (Join-Path $bin "ggml*.dll") | Copy-Item -Destination $pack

# The CUDA runtime DLLs the build links against. Copying only the needed
# patterns keeps the pack far smaller than a full toolkit.
$cudaBin = Join-Path $env:CUDA_PATH "bin"
foreach ($pattern in @("cudart64_*.dll", "cublas64_*.dll", "cublasLt64_*.dll",
                       "nvrtc64_*.dll", "nvrtc-builtins64_*.dll")) {
  Get-ChildItem (Join-Path $cudaBin $pattern) -ErrorAction SilentlyContinue |
    Copy-Item -Destination $pack
}

$license = Join-Path $src "LICENSE"
if (Test-Path $license) { Copy-Item $license (Join-Path $pack "WHISPER-LICENSE.txt") }

New-Item -ItemType Directory -Force -Path "dist" | Out-Null
$zip = "dist\OpenNote-v$appVersion-whisper-cuda-win-x64.zip"
if (Test-Path $zip) { Remove-Item -Force $zip }
Compress-Archive -Path (Join-Path $pack "*") -DestinationPath $zip -CompressionLevel Optimal

Write-Host "Created $zip ({0:N0} MB)" -f ((Get-Item $zip).Length / 1MB)
