# Build the optional CUDA whisper.cpp pack for Windows.
#
# The pack is published as a separate release asset. It is deliberately not
# part of the installer: the CUDA runtime DLLs alone are hundreds of megabytes
# and are only useful on machines with a recent NVIDIA driver.
#
# Usage:
#   scripts\build_whisper_cuda.ps1
#   scripts\build_whisper_cuda.ps1 -Version v1.9.6
#   scripts\build_whisper_cuda.ps1 -Generator Ninja
#
# The Visual Studio generator needs the CUDA MSBuild integration (the
# CUDAToolkit .props under BuildCustomizations). CUDA 12.4 only ships those for
# VS 2022 and earlier, so on a runner with VS 18 CMake stops with
# "No CUDA Toolset found". Ninja drives nvcc directly and needs no props.
param(
  [string]$Version = "v1.9.6",
  [string]$Generator = ""
)

$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")

# Jimver/cuda-toolkit normally exports CUDA_PATH, but the variable is missing
# on runners where the toolkit was preinstalled, so fall back to the standard
# install directory instead of failing the optional pack outright.
$cudaRoot = $env:CUDA_PATH
if (-not $cudaRoot -or -not (Test-Path (Join-Path $cudaRoot "bin\nvcc.exe"))) {
  $fallback = "C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA\v12.4"
  if (Test-Path (Join-Path $fallback "bin\nvcc.exe")) {
    $cudaRoot = $fallback
  }
}
if (-not $cudaRoot -or -not (Test-Path (Join-Path $cudaRoot "bin\nvcc.exe"))) {
  throw "CUDA toolkit not found (CUDA_PATH='$env:CUDA_PATH'). Install the CUDA toolkit before building the CUDA pack."
}
$env:CUDA_PATH = $cudaRoot
Write-Host "Using CUDA at $cudaRoot"
& (Join-Path $cudaRoot "bin\nvcc.exe") --version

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

# The MSVC of the runner is newer than CUDA 12.4 officially supports; nvcc
# only warns with this flag instead of refusing the host compiler.
$env:NVCC_PREPEND_FLAGS = "-allow-unsupported-compiler"

$generatorArgs = @()
if ($Generator -ne "") { $generatorArgs = @("-G", $Generator) }

$configureArgs = @("-S", $src, "-B", $build) + $generatorArgs + @(
  "-DCMAKE_BUILD_TYPE=Release",
  "-DCUDAToolkit_ROOT=$cudaRoot",
  "-DCMAKE_CUDA_COMPILER=$(Join-Path $cudaRoot 'bin\nvcc.exe')",
  "-DGGML_NATIVE=OFF",
  "-DGGML_CUDA=ON",
  # SASS for Pascal/Turing/Ampere/Ada, plus PTX for a future generation
  # (RTX 50 and later): PTX is tiny to compile and lets the driver JIT on cards
  # that are not in this list, instead of failing with "no kernel image".
  "-DCMAKE_CUDA_ARCHITECTURES=61;75;86;89;89-virtual",
  "-DWHISPER_BUILD_TESTS=OFF",
  "-DWHISPER_BUILD_SERVER=OFF",
  "-DWHISPER_BUILD_EXAMPLES=ON"
)

Write-Host "Building whisper.cpp $Version with CUDA (CUDA_PATH=$env:CUDA_PATH, generator=$(if ($Generator) { $Generator } else { 'default' }))"
cmake @configureArgs
if ($LASTEXITCODE -ne 0 -and (Test-Path (Join-Path $build "CMakeCache.txt"))) {
  # A cached build dir from another runner image or generator (VS 17 vs 18,
  # different cl.exe) cannot be reused; start from a clean directory.
  Write-Host "Configure failed with an existing cache; clearing $build and retrying"
  Remove-Item -Recurse -Force $build
  cmake @configureArgs
}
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

# `-f` after Write-Host binds to -ForegroundColor, not the format operator;
# parenthesising the expression keeps it a format string.
Write-Host ("Created $zip ({0:N0} MB)" -f ((Get-Item $zip).Length / 1MB))
