# open-note-cli 0.4.0

从终端读写本地 OpenNote：笔记、任务、记忆、技能和自动化。CLI 直接使用 App 的 SQLite
数据库，不启动桌面端，也不需要 API Key。

## 安装

```bash
pip install open-note-cli
opennote --version
```

需要 Python 3.10+。安装时会自动带上 `open-note-core`。

## 常用命令

```bash
opennote note list
opennote note search "会议"
opennote note show <note-id>
opennote note create "周会纪要" --content "..." --tag work --category meeting
opennote note edit <note-id> --title "周会纪要（定稿）" --favorite
opennote note delete <note-id>
opennote note list --trash
opennote note restore <note-id>

opennote task add "跟进设计稿" --due "2026-12-04 18:00" --priority high
opennote task list
opennote task done <task-id>

opennote memory list
opennote skill list
opennote automation list
opennote db stats
```

`note create` / `note edit` 可用 `--file content.md` 从文件读取正文；`--content` 与
`--file` 互斥。`note edit` 用 `--no-favorite` 取消收藏。

## 全局选项

`--db` 和 `--json` 可以放在子命令前，也可以放在子命令后：

```bash
opennote --db "/path/to/opennote.db" --json note list
opennote note list --db "/path/to/opennote.db" --json
```

也可以设置环境变量：

```bash
export OPENNOTE_DB="/path/to/opennote.db"
opennote db path
```

不指定时会自动寻找 macOS / Windows / Linux 的默认 OpenNote 数据库；找不到时创建一个兼容
schema 的新库。

## JSON 输出

所有列表和详情命令都支持 `--json`，适合脚本和 Agent 工具调用：

```bash
opennote note search "RAG" --json
opennote task list --status open --json
opennote db stats --json
```

## 退出码

- `0`：成功
- `1`：目标不存在（笔记 / 任务）
- `2`：参数错误，例如 `note edit` 没有指定任何要修改的字段

## 数据库兼容

CLI 与 OpenNote 3.2.14 共用 schema v3，能打开 2.x / 3.x 旧库并自动补列；不会删除旧笔记。
App 正在运行时也可以读写。App 仍然是 schema 迁移的权威方。

## 相关包

- [`open-note-core`](https://pypi.org/project/open-note-core/)：共享存储
- [`open-note-mcp`](https://pypi.org/project/open-note-mcp/)：MCP Server
- [更新日志](https://github.com/The-Flash-7/open-note/blob/main/packages/CHANGELOG.md)

## License

Apache-2.0。见 [LICENSE](LICENSE)。
