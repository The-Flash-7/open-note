# open-note-mcp 0.4.0

OpenNote 的本地 MCP Server。通过 stdio 把笔记、任务、记忆、技能和自动化暴露给任意 MCP
客户端；不运行模型，也不把数据发到远端。

## 安装

```bash
pip install open-note-mcp
open-note-mcp --version
```

需要 Python 3.10+。安装时会自动带上 `open-note-core` 和官方 `mcp` SDK。

## 客户端配置

```json
{
  "mcpServers": {
    "open-note": {
      "command": "open-note-mcp",
      "args": ["--db", "/Users/you/Library/Application Support/net.zsdn.opennote/opennote.db"]
    }
  }
}
```

也可以不传 `--db`，让服务自动发现默认数据库；或用环境变量：

```json
{
  "mcpServers": {
    "open-note": {
      "command": "open-note-mcp",
      "env": {
        "OPENNOTE_DB": "/path/to/opennote.db"
      }
    }
  }
}
```

## 工具

| 工具 | 作用 |
|---|---|
| `search_notes` | 关键词 + 片段索引搜索 |
| `list_notes` | 按置顶 / 更新时间列出笔记 |
| `get_note` | 读取完整正文和元数据 |
| `create_note` / `update_note` | 创建、修改笔记 |
| `delete_note` / `restore_note` | 移入回收站、恢复、永久删除 |
| `list_categories` / `list_tags` | 分类与标签 |
| `list_tasks` / `create_task` / `complete_task` | 任务 |
| `list_memories` | 分层长期记忆 |
| `list_skills` / `list_automations` | 技能与自动化 |
| `open_note_db` | 数据库路径与记录数 |

## 资源与提示

- 资源：`opennote://stats`、`opennote://recent-notes`
- 提示模板：`weekly_review`（回顾最近一周笔记与未完成任务）

## 版本

MCP 初始化握手返回的服务器版本是 `0.4.0`；命令行 `open-note-mcp --version` 同样输出
`open-note-mcp 0.4.0`。

## 安全与兼容

- 仅通过 stdio 本地通信，不监听网络端口。
- 与 OpenNote 3.2.14 共用 schema v3；能打开 2.x / 3.x 旧库，自动补列但不删数据。
- App 正在运行时也可以读写；App 仍是 schema 迁移的权威方。
- 删除、恢复、完成任务找不到目标时返回明确提示，不会假装成功。
- 依赖 `mcp>=1.0,<2`。MCP SDK 2.x 已把 `FastMCP` 改名为 `MCPServer`，本版本暂不跟进。

## 相关包

- [`open-note-core`](https://pypi.org/project/open-note-core/)：共享存储
- [`open-note-cli`](https://pypi.org/project/open-note-cli/)：终端命令
- [更新日志](https://github.com/The-Flash-7/open-note/blob/main/packages/CHANGELOG.md)

## License

Apache-2.0。见 [LICENSE](LICENSE)。
