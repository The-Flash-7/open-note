# OpenNote Python 包

三个包共用 schema v3 和版本号：

| 包 | 入口 | 作用 |
|---|---|---|
| `open-note-core` | `open_note_core` | SQLite schema、存储、检索、路径发现 |
| `open-note-cli` | `opennote` | 终端读写笔记 / 任务 / 记忆 |
| `open-note-mcp` | `open-note-mcp` | MCP stdio server |

## 本地测试

```bash
python3 -m unittest discover -s packages/tests -v
```

MCP 测试需要 `mcp>=1.0,<2`；未安装时会自动跳过 MCP 用例。

## 构建

```bash
./scripts/build_packages.sh
twine check packages/*/dist/*
```

## 发布到 PyPI

先做一次 dry-run（构建 + `twine check`，不上传）：

```bash
./scripts/publish_packages.sh --dry-run
```

正式上传：

```bash
PYPI_TOKEN="pypi-..." ./scripts/publish_packages.sh
```

也可以把 token 作为参数（会进入 shell 历史，不推荐）：

```bash
./scripts/publish_packages.sh "pypi-..."
```

上传到 TestPyPI：

```bash
./scripts/publish_packages.sh --test "pypi-..."
```

脚本会检查工作区是否干净、三个包版本是否一致，并按 core → cli → mcp 顺序上传。重复执行时
`--skip-existing` 会跳过已存在的文件。

上传后从 PyPI 做一次干净安装 + 0.3.2 升级 + MCP 协议验证：

```bash
./scripts/verify_pypi_packages.sh 0.4.0
```

## 版本

更新版本时需要同步修改：

- `packages/*/pyproject.toml`
- `packages/*/src/*/__init__.py`
- `packages/open-note-cli/src/open_note_cli/cli.py` 的 `__version__`
- `packages/open-note-mcp/src/open_note_mcp/mcp_server.py` 的 `__version__`
- `packages/CHANGELOG.md` 与根 README 的版本表

更新日志见 [CHANGELOG.md](CHANGELOG.md)。
