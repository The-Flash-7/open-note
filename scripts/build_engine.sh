#!/usr/bin/env bash
# Build the standalone OpenNote engine and refresh the source fallback zip.
# Windows without Git Bash: use scripts/build_engine.py or scripts/build_engine.bat.
set -euo pipefail

cd "$(dirname "$0")/.."
PYTHON="${PYTHON:-python3}"

"$PYTHON" -m pip install -r engine/requirements.txt pyinstaller

# Keep PyInstaller's work files out of Flutter's build/ directory.
rm -rf .pyinstaller/engine
mkdir -p .pyinstaller/engine
"$PYTHON" -m PyInstaller \
  --noconfirm --clean --onefile \
  --name opennote-engine \
  --distpath dist \
  --workpath .pyinstaller/engine \
  --specpath .pyinstaller \
  --collect-all onnxruntime \
  --collect-all tokenizers \
  --collect-data pdfminer \
  --collect-data pdfplumber \
  --exclude-module onnxruntime.quantization \
  --exclude-module onnx \
  engine/main.py

case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) BINARY="opennote-engine.exe" ;;
  *) BINARY="opennote-engine" ;;
esac

mkdir -p assets/engine
cp "dist/$BINARY" "assets/engine/$BINARY"
if [ "$BINARY" != "opennote-engine.exe" ]; then
  chmod +x "assets/engine/$BINARY"
fi

# The source zip is used when the host has Python but no bundled binary.
# Refresh it here so it cannot drift from engine/.
"$PYTHON" - <<'PY'
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

root = Path('engine')
out = Path('assets/engine.zip')
with ZipFile(out, 'w', ZIP_DEFLATED) as archive:
    for path in sorted(root.rglob('*')):
        if not path.is_file() or '__pycache__' in path.parts or path.suffix == '.pyc':
            continue
        relative = path.relative_to(root)
        if relative.parts and relative.parts[0] == 'tests':
            continue
        archive.write(path, relative.as_posix())
print(f'Refreshed {out} ({out.stat().st_size} bytes)')
PY

echo "Built assets/engine/$BINARY and assets/engine.zip"
