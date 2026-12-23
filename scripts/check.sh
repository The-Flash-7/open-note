#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
flutter --no-version-check analyze --no-fatal-infos
flutter --no-version-check test
python3 -m py_compile engine/main.py engine/opennote_engine/*.py
python3 -m unittest discover -s scripts/tests -v
python3 -m unittest discover -s engine/tests -v
PYTHONPATH=packages/open-note-core/src:packages/open-note-cli/src:packages/open-note-mcp/src \
  python3 packages/open-note-cli/src/open_note_cli/cli.py --version
PYTHONPATH=packages/open-note-core/src:packages/open-note-cli/src:packages/open-note-mcp/src \
  python3 -m unittest discover -s packages/tests -v
