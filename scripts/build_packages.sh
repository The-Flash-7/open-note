#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../packages"
python3 -m pip install --upgrade build
for package in open-note-core open-note-cli open-note-mcp; do
  rm -rf "$package/dist" "$package/build" "$package"/src/*.egg-info
  (cd "$package" && python3 -m build)
done
