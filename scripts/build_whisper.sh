#!/usr/bin/env bash
# Build whisper.cpp for macOS and stage the runtime into assets/whisper/.
#
# The staged directory is flat on purpose: whisper-cli loads its dylibs through
# @rpath, so the installer only has to copy every asset file into one folder and
# the binaries keep working from the app data directory.
#
# Usage:
#   scripts/build_whisper.sh                 # host arch
#   scripts/build_whisper.sh --arch x86_64   # cross-build for Intel Macs
set -euo pipefail

cd "$(dirname "$0")/.."

WHISPER_VERSION="${WHISPER_VERSION:-v1.9.6}"
DEPLOYMENT_TARGET="${DEPLOYMENT_TARGET:-14.0}"
ARCH="$(uname -m)"
WORK="${WORK:-.build/whisper}"

while [ $# -gt 0 ]; do
  case "$1" in
    --arch) ARCH="$2"; shift 2 ;;
    --version) WHISPER_VERSION="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

case "$ARCH" in
  arm64|aarch64) ARCH=arm64 ;;
  x86_64|x64) ARCH=x86_64 ;;
  *) echo "unsupported arch: $ARCH" >&2; exit 2 ;;
esac

SRC="$WORK/whisper.cpp-$WHISPER_VERSION-$ARCH"
BUILD="$SRC/build"

if [ ! -d "$SRC/.git" ] && [ ! -f "$SRC/CMakeLists.txt" ]; then
  rm -rf "$SRC"
  mkdir -p "$WORK"
  echo "Fetching whisper.cpp $WHISPER_VERSION"
  git clone --depth 1 --branch "$WHISPER_VERSION" \
    https://github.com/ggml-org/whisper.cpp "$SRC"
fi

echo "Building whisper.cpp $WHISPER_VERSION for macOS $ARCH (min $DEPLOYMENT_TARGET)"
cmake -S "$SRC" -B "$BUILD" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_ARCHITECTURES="$ARCH" \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" \
  -DGGML_NATIVE=OFF \
  -DWHISPER_BUILD_TESTS=OFF \
  -DWHISPER_BUILD_EXAMPLES=ON \
  -DWHISPER_BUILD_SERVER=OFF >/dev/null

cmake --build "$BUILD" --config Release -j "$(sysctl -n hw.ncpu 2>/dev/null || echo 4)" \
  --target whisper-cli >/dev/null

BIN="$BUILD/bin"
OUT="assets/whisper"
rm -rf "$OUT"
mkdir -p "$OUT"

# Only the CLI and the libraries it actually loads. The versioned symlinks are
# resolved so the asset bundle contains plain files with the names the loader
# asks for ("@rpath/libwhisper.1.dylib" and friends).
copy_lib() {
  local base="$1"
  local real
  real="$(readlink "$BIN/$base")" || true
  if [ -n "${real:-}" ]; then
    cp "$BIN/$real" "$OUT/$base"
  else
    cp "$BIN/$base" "$OUT/$base"
  fi
}

cp "$BIN/whisper-cli" "$OUT/whisper-cli"
for lib in libwhisper.1.dylib libggml.1.dylib libggml-base.1.dylib \
  libggml-cpu.1.dylib libggml-blas.1.dylib libggml-metal.1.dylib; do
  copy_lib "$lib"
done

chmod +x "$OUT/whisper-cli"

# cmake records the build directory as an absolute LC_RPATH. Replace it with a
# relative one so the binary runs from any directory (app data folder, tests).
for lib in "$OUT"/*.dylib; do
  otool -l "$lib" | awk '/LC_RPATH/{getline; getline; print $2}' | while read -r rpath; do
    [ -n "$rpath" ] && install_name_tool -delete_rpath "$rpath" "$lib" 2>/dev/null || true
  done
  install_name_tool -add_rpath @loader_path "$lib" 2>/dev/null || true
  codesign --force --sign - "$lib" >/dev/null 2>&1 || true
done

otool -l "$OUT/whisper-cli" | awk '/LC_RPATH/{getline; getline; print $2}' | while read -r rpath; do
  [ -n "$rpath" ] && install_name_tool -delete_rpath "$rpath" "$OUT/whisper-cli" 2>/dev/null || true
done
install_name_tool -add_rpath @executable_path "$OUT/whisper-cli" 2>/dev/null || true
codesign --force --sign - "$OUT/whisper-cli" >/dev/null 2>&1 || true

cp "$SRC/LICENSE" "$OUT/WHISPER-LICENSE.txt" 2>/dev/null || true
printf "%s\n" "$WHISPER_VERSION" > "$OUT/VERSION.txt"

echo "Staged $(du -sh "$OUT" | cut -f1) into $OUT:"
ls -1 "$OUT"
