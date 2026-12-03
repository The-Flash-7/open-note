#!/usr/bin/env bash
# Verify the published CLI/MCP packages from PyPI in a clean virtualenv.
# Usage: ./scripts/verify_pypi_packages.sh [version]
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-$(grep -m1 '^version = ' packages/open-note-core/pyproject.toml | cut -d'"' -f2)}"
PACKAGES=(open-note-core open-note-cli open-note-mcp)

python3 - "$VERSION" <<'PY'
import json
import sys
import urllib.request

version = sys.argv[1]
for package in ("open-note-core", "open-note-cli", "open-note-mcp"):
    with urllib.request.urlopen(f"https://pypi.org/pypi/{package}/json", timeout=20) as response:
        data = json.load(response)
    files = data.get("releases", {}).get(version, [])
    if not files:
        raise SystemExit(f"{package} {version} 尚未出现在 PyPI")
    kinds = {item["packagetype"] for item in files}
    if "bdist_wheel" not in kinds or "sdist" not in kinds:
        raise SystemExit(f"{package} {version} 缺少 wheel 或 sdist：{sorted(kinds)}")
    print(f"{package} {version}: {len(files)} files")
PY

TMP_DIR="$(mktemp -d -t opennote-pypi-verify.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT
python3 -m venv "$TMP_DIR/venv"
VENV="$TMP_DIR/venv"
PIP="$VENV/bin/pip"

echo "===== install previous 0.3.2"
"$PIP" install -q "open-note-core==0.3.2" "open-note-cli==0.3.2" "open-note-mcp==0.3.2"

echo "===== upgrade to $VERSION from PyPI"
"$PIP" install -q --upgrade \
  "open-note-core==$VERSION" "open-note-cli==$VERSION" "open-note-mcp==$VERSION"

"$VENV/bin/python" - "$VERSION" <<'PY'
import importlib.metadata
import sys

expected = sys.argv[1]
for package in ("open-note-core", "open-note-cli", "open-note-mcp"):
    actual = importlib.metadata.version(package)
    if actual != expected:
        raise SystemExit(f"{package}: 期望 {expected}，实际 {actual}")
    print(f"{package} {actual}")
PY

"$VENV/bin/opennote" --version
"$VENV/bin/open-note-mcp" --version

DB="$TMP_DIR/verify.db"
"$VENV/bin/opennote" note create "PyPI 验证" --content "从 PyPI 安装后的笔记。" \
  --tag verify --db "$DB" --json >/dev/null
"$VENV/bin/opennote" note search "PyPI" --db "$DB" --json >/dev/null

"$VENV/bin/python" - "$DB" "$VENV/bin/open-note-mcp" <<'PY'
import asyncio
import json
import sys

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client

db, executable = sys.argv[1], sys.argv[2]

async def main() -> None:
    params = StdioServerParameters(command=executable, args=["--db", db])
    async with stdio_client(params) as (read, write):
        async with ClientSession(read, write) as session:
            init = await session.initialize()
            tools = await session.list_tools()
            if len(tools.tools) != 16:
                raise SystemExit(f"MCP 工具数量异常：{len(tools.tools)}")
            result = await session.call_tool("list_notes", {"limit": 5})
            notes = json.loads(result.content[0].text)
            if not notes:
                raise SystemExit("MCP 读不到 CLI 创建的笔记")
            print(f"MCP {init.serverInfo.version}: {len(tools.tools)} tools, {len(notes)} note")

asyncio.run(main())
PY

"$PIP" check
echo "PyPI 验证通过：$VERSION"
