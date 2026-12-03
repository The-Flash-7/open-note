# open-note-core 0.4.0

OpenNote 的共享存储层：一套 SQLite schema、检索和数据库迁移，同时供桌面 App、CLI 与
MCP Server 使用。

## 安装

```bash
pip install open-note-core
```

需要 Python 3.10+，运行时没有第三方依赖。

## 快速开始

```python
from open_note_core import OpenNoteStore

store = OpenNoteStore()  # 自动寻找默认数据库，或传 --db 的路径
print(store.stats())

note = store.create_note(
    "周会纪要",
    "第一段：发布计划。\n\n第二段：搜索验证。",
    category="meeting",
    tags=["work", "release"],
)
print(store.search_notes("发布")[0]["title"])
store.close()
```

也可以显式指定数据库：

```python
store = OpenNoteStore("/path/to/opennote.db")
```

## 提供什么

- **schema v3**：笔记、分类、标签、附件、对话、记忆、任务、技能、插件、自动化与运行记录。
- **安全打开旧库**：兼容 OpenNote 2.x / 3.x，只补缺失的表和列，不删除旧数据。
- **应用共存**：WAL 模式与 5 秒 busy timeout，App 正在运行时也能读写。
- **中文检索**：FTS5 + 中文二元组；没有本地向量模型时仍能做关键词和片段检索。
- **路径发现**：macOS、Windows、Linux 的默认数据目录，以及 `OPENNOTE_DB` 环境变量。
- **CRUD API**：笔记、任务、记忆、分类、标签、技能、自动化与统计。

App 仍然是 schema 迁移的权威方；`open-note-core` 的建表逻辑是防御性和幂等的。

## 相关包

- [`open-note-cli`](https://pypi.org/project/open-note-cli/)：终端命令 `opennote`
- [`open-note-mcp`](https://pypi.org/project/open-note-mcp/)：MCP stdio server
- [更新日志](https://github.com/The-Flash-7/open-note/blob/main/packages/CHANGELOG.md)

## License

Apache-2.0。见 [LICENSE](LICENSE)。
