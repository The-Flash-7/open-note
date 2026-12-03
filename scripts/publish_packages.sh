#!/usr/bin/env bash
# Build, verify and upload the three OpenNote Python packages to PyPI.
#
# Usage:
#   PYPI_TOKEN=pypi-... ./scripts/publish_packages.sh
#   ./scripts/publish_packages.sh pypi-...
#   ./scripts/publish_packages.sh --test pypi-...   # TestPyPI
#   ./scripts/publish_packages.sh --dry-run         # build + check only
#
# Passing the token as an argument can leave it in shell history. Prefer the
# PYPI_TOKEN environment variable or run without a token to get a hidden prompt.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."

usage() {
  sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'
}

TOKEN="${PYPI_TOKEN:-}"
TEST_PYPI=0
DRY_RUN=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --test)
      TEST_PYPI=1
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --token)
      TOKEN="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "未知参数：$1" >&2
      usage >&2
      exit 2
      ;;
    *)
      TOKEN="$1"
      shift
      ;;
  esac
done

if [[ ! -x scripts/build_packages.sh ]]; then
  echo "找不到 scripts/build_packages.sh" >&2
  exit 1
fi
command -v twine >/dev/null 2>&1 || {
  echo "缺少 twine，请先运行：python3 -m pip install --upgrade twine" >&2
  exit 1
}

if [[ "$DRY_RUN" -eq 0 && -z "$TOKEN" ]]; then
  if [[ -t 0 ]]; then
    read -rsp "PyPI API token: " TOKEN
    echo
  else
    echo "没有 token。请设置 PYPI_TOKEN，或把 token 作为参数传入。" >&2
    exit 2
  fi
fi
if [[ "$DRY_RUN" -eq 0 && -z "$TOKEN" ]]; then
  echo "token 为空" >&2
  exit 2
fi

if ! git diff --quiet || ! git diff --cached --quiet; then
  echo "工作区有未提交的改动，拒绝发布。先提交或 stash。" >&2
  exit 1
fi

VERSION="$(grep -m1 '^version = ' packages/open-note-core/pyproject.toml | cut -d'"' -f2)"
for package in open-note-cli open-note-mcp; do
  current="$(grep -m1 '^version = ' "packages/$package/pyproject.toml" | cut -d'"' -f2)"
  if [[ "$current" != "$VERSION" ]]; then
    echo "版本不一致：open-note-core=$VERSION，$package=$current" >&2
    exit 1
  fi
done
echo "准备发布 OpenNote Python 包 $VERSION"

BUILD_LOG="$(mktemp -t opennote-package-build.XXXXXX.log)"
if ! ./scripts/build_packages.sh >"$BUILD_LOG" 2>&1; then
  echo "构建失败，日志：$BUILD_LOG" >&2
  tail -40 "$BUILD_LOG" >&2
  exit 1
fi
twine check packages/*/dist/*
rm -f "$BUILD_LOG"

if [[ "$DRY_RUN" -eq 1 ]]; then
  echo
  echo "dry-run 完成：wheel 和 sdist 已构建并通过 twine check。"
  echo "正式上传命令："
  if [[ "$TEST_PYPI" -eq 1 ]]; then
    echo "  PYPI_TOKEN=... ./scripts/publish_packages.sh --test"
  else
    echo "  PYPI_TOKEN=... ./scripts/publish_packages.sh"
  fi
  exit 0
fi

if [[ "$TEST_PYPI" -eq 1 ]]; then
  REPO=(--repository-url "https://test.pypi.org/legacy/")
  echo "上传到 TestPyPI（依赖解析请使用 --extra-index-url https://pypi.org/simple/）"
else
  REPO=()
  echo "上传到 PyPI"
fi

for package in open-note-core open-note-cli open-note-mcp; do
  echo "===== uploading $package $VERSION"
  TWINE_USERNAME=__token__ TWINE_PASSWORD="$TOKEN" \
    twine upload --non-interactive --skip-existing \
    ${REPO[@]+"${REPO[@]}"} \
    "packages/$package/dist/"*
done

echo
echo "上传完成。验证："
echo "  python3 -m pip index versions open-note-cli"
echo "  open-note-mcp --version"
