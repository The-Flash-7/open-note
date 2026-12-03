# 安装 OpenNote MCP

OpenNote MCP 通过 stdio 读取 App 使用的同一个 SQLite 数据库。它不运行 Agent，模型编排由
MCP 客户端负责。

## 前置条件

- Python 3.10+
- 已安装 OpenNote App，或至少有一个可读的 `opennote.db`

默认数据库位置：

| 平台 | 路径 |
|---|---|
| macOS | `~/Library/Application Support/net.zsdn.opennote/opennote.db` |
| Windows | `%APPDATA%/net.zsdn.opennote/opennote.db` |
| Linux | `~/.local/share/net.zsdn.opennote/opennote.db` |

## 安装

从 PyPI：

```bash
pip install open-note-mcp
open-note-mcp --version
```

从仓库开发：

```bash
pip install -e packages/open-note-core -e packages/open-note-mcp
```

## 客户端配置

### OpenCode

在项目根目录或 `~/.config/opencode/opencode.json` 中加入：

```json
{
  "$schema": "https://opencode.ai/config.json",
  "mcp": {
    "open-note": {
      "type": "local",
      "command": [
        "open-note-mcp",
        "--db",
        "/Users/you/Library/Application Support/net.zsdn.opennote/opennote.db"
      ],
      "enabled": true
    }
  }
}
```

### Claude Desktop

在 `claude_desktop_config.json` 中加入：

```json
{
  "mcpServers": {
    "open-note": {
      "command": "open-note-mcp",
      "args": [
        "--db",
        "/Users/you/Library/Application Support/net.zsdn.opennote/opennote.db"
      ]
    }
  }
}
```

Windows 路径需要写成 JSON 转义形式，例如
`C:\\Users\\you\\AppData\\Roaming\\net.zsdn.opennote\\opennote.db`。

如果不传 `--db`，服务端使用 `OPENNOTE_DB` 环境变量；再没有就使用当前平台的默认路径。

## 工具

| 工具 | 作用 |
|---|---|
| `search_notes` | 关键词 + 片段索引搜索 |
| `list_notes` | 按置顶 / 更新时间列出笔记，可按分类、收藏、回收站过滤 |
| `get_note` | 读取完整正文和元数据 |
| `create_note` | 创建 Markdown / 纯文本 / 代码笔记 |
| `update_note` | 修改标题、正文、分类、收藏状态 |
| `delete_note` | 移入回收站；`hard=true` 永久删除 |
| `restore_note` | 从回收站恢复 |
| `list_categories` | 分类及笔记数量 |
| `list_tags` | 标签及使用次数 |
| `list_tasks` | 按 `open` / `done` / `cancelled` 列出任务 |
| `create_task` | 创建任务，支持截止时间、优先级、关联笔记 |
| `complete_task` | 完成任务 |
| `list_memories` | 查看分层长期记忆 |
| `list_skills` | 查看已安装技能 |
| `list_automations` | 查看自动化及下次运行时间 |
| `open_note_db` | 显示数据库路径与记录数 |

## 资源与提示

- 资源 `opennote://stats`：数据库统计
- 资源 `opennote://recent-notes`：最近更新的 10 篇笔记
- 提示 `weekly_review`：按固定结构生成周复盘

## 验证

```bash
open-note-mcp --version
# 在客户端中问：
# 列出我的笔记
# 搜索“会议”
# 创建一个标题为“测试”的笔记
```

也可以直接检查 MCP 初始化：

```bash
printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"0"}}}' \
  | open-note-mcp --db "/path/to/opennote.db"
```

## 常见问题

### `open-note-mcp: command not found`

确认 Python 的 `Scripts` / `bin` 目录在 `PATH` 中：

```bash
python3 -m pip show -f open-note-mcp | grep -E 'Location|bin'
```

也可以直接用模块启动：

```bash
python3 -m open_note_mcp --db "/path/to/opennote.db"
```

### 数据库被占用

App 使用 WAL 模式，MCP 读取时不需要停止 App。不要同时用两个进程执行写操作；写入冲突时
SQLite 会返回 busy，重试即可。

### 读不到刚写的笔记

MCP 每次调用都读取数据库当前状态。确认 App 已经完成保存，并且 `--db` 指向的是同一个文件。
