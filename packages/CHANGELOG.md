# OpenNote Python 包更新日志

三个包 `open-note-core`、`open-note-cli`、`open-note-mcp` 使用同一版本号，共用同一份
SQLite schema。

## 0.4.0 — 2026-12-03

首个与 OpenNote 3.2 稳定版一起发布的 Python 工具版本。

### open-note-core

- 提供与桌面端一致的 schema v3：笔记、分类、标签、附件、对话、记忆、任务、技能、插件、
  自动化与运行记录。
- 支持打开 2.x / 3.x 数据库：只补缺失的表和列，不删除旧数据；使用 WAL 与 5 秒 busy
  timeout，能和正在运行的 App 共存。
- 中文检索使用 FTS5 + 二元组；没有向量模型时仍可做关键词和片段检索。
- 自动发现 macOS / Windows / Linux 的默认数据库位置，也支持 `OPENNOTE_DB`。

### open-note-cli

- 新增完整命令：`note list/search/show/create/edit/delete/restore`、
  `task list/add/done`、`memory list`、`skill list`、`automation list`、
  `db path/stats`。
- `--db` 和 `--json` 可以放在子命令前或后，例如 `opennote note list --json`。
- 表格按中文显示宽度对齐；`--json` 输出适合脚本处理。
- 删除、恢复、完成任务时会检查目标是否存在，找不到返回退出码 1，不再假成功。
- `note edit` 支持 `--favorite` / `--no-favorite`，且 `--content` 与 `--file` 互斥。
- 去掉旧版对未声明 `packaging` 模块的依赖；在全新虚拟环境里 `opennote --version` 可直接运行。

### open-note-mcp

- 16 个工具：笔记增删改查、搜索、分类、标签、任务、记忆、技能、自动化和数据库统计。
- 2 个资源：`opennote://stats`、`opennote://recent-notes`。
- 1 个提示模板：`weekly_review`。
- MCP 初始化返回的服务器版本改为包版本 `0.4.0`，不再显示 MCP SDK 的版本。
- 依赖固定为 `mcp>=1.0.0,<2`；MCP SDK 2.x 把 FastMCP 改名为 MCPServer，0.4.0 暂不跟进，
  避免安装后直接启动失败。
- 删除、恢复、完成任务找不到目标时返回明确提示。

### 兼容性

- Python 3.10+。
- 与 OpenNote 3.2.14 桌面端使用同一个数据库；App 仍是 schema 迁移的权威方。
- 已用真实 App 数据库副本验证列表、搜索、统计和写入流程。

## 0.3.2

上一个已发布版本。0.4.0 在此基础上补齐稳定的 CLI/MCP 工具面、错误处理和版本文档。
