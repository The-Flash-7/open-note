<p align="center">
  <img src="docs/images/hero.jpg" alt="OpenNote 3.2 — 本地优先的智能笔记 Agent Harness" width="100%">
</p>

<p align="center">
  <a href="https://opennote.zsdn.net/"><b>官网</b></a>
  &nbsp;·&nbsp;
  <a href="https://docs.opennote.zsdn.net/"><b>文档</b></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/The-Flash-7/open-note/releases"><b>发布记录</b></a>
  &nbsp;·&nbsp;
  <a href="#快速开始"><b>快速开始</b></a>
</p>

<p align="center">
  <img alt="version" src="https://img.shields.io/badge/version-3.3.2-12a86e">
  <img alt="flutter" src="https://img.shields.io/badge/Flutter-3.41%2B-54c5f8?logo=flutter&logoColor=white">
  <img alt="python" src="https://img.shields.io/badge/Python-3.10%2B-3776ab?logo=python&logoColor=white">
  <img alt="cli and mcp" src="https://img.shields.io/badge/CLI%20%2F%20MCP-0.4.0-0b9d68">
  <img alt="license" src="https://img.shields.io/badge/license-Apache--2.0-12a86e">
</p>

<p align="center">
  <sub>macOS 14+ · Windows 10+ · Ubuntu 24.04+ &nbsp;&nbsp;|&nbsp;&nbsp; 本地 SQLite &nbsp;&nbsp;|&nbsp;&nbsp; <a href="README.md">English</a> / <a href="README.zh-CN.md">简体中文</a></sub>
</p>

---

## 一分钟了解 OpenNote

OpenNote 不是「聊天框旁边放一个笔记列表」。

<p align="center">
  <img src="docs/images/workspace-agent.png" alt="OpenNote 笔记工作区：分类、搜索、Markdown 预览" width="100%">
</p>

#### OpenNote 3.3 有全新的 Agent Harness 内核，让 Cici 在真实的工作区里 检索、引用、整理和执行。问答模式只读、逐段引用、深入追问、反向提问；Agent 模式可以动手改笔记、建任务、调工具。
#### 全新设计的UI，精致美观，引入沉浸式Agent模式，让注意力只集中在和Agent对话上，剩下了一切都交给Agent。
#### 灵活的扩展能力，技能中心、插件系统，自己动手定义技能与插件。

| 能力           | 你得到什么                                                         |
|--------------|---------------------------------------------------------------|
| **笔记工作区**    | Markdown / 纯文本 / 代码三种格式，分类、标签、收藏、回收站、全文搜索、图片附件、PDF 导出         |
| **问答模式**     | 只读访问本地笔记，先检索再回答，逐段标注来源；没有可靠依据时明确说明缺口；学习神器，提问引导，打破砂锅问到底，适合深入研究 |
| **Agent 模式** | 原生工具调用、需求契约、上下文压缩、多 Agent 委派；高风险操作先确认                         |
| **本地知识库**    | FTS5 中文二元组 + 本地向量 + RRF 融合，引擎不可用时自动降级为全文检索                    |
| **技能与扩展**    | 兼容 Agent Skills 的 `SKILL.md` 包、ZIP 导入、标签筛选、插件与 MCP            |
| **自动化**      | 从笔记和对话识别时间承诺，生成待办、提醒与日历事件；支持定时 / 事件 / 关键词触发                   |
| **音视频转笔记**   | 链接或本地文件 → 内置 whisper.cpp 转录（macOS Metal / Windows 可选 CUDA）→ AI 结构化整理 |
| **实时语音转录** | macOS 菜单栏实时语音转文字，借助系统 Speech 识别 → AI 结构化整理成笔记                     |
| **桌面优先**     | macOS / Windows / Linux 原生编译       |

## 界面

> 以下均为 macOS 端的真实完整窗口截图，Windows / Linux 的
> 标题栏和窗口控件布局略有差异。

### 笔记工作区

<p align="center">
  <img src="docs/images/gif/workspace-agent.gif" alt="OpenNote 笔记工作区：分类、搜索、Markdown 预览" width="100%">
</p>

- **三种格式**：Markdown 实时预览、纯文本、带语法高亮的代码编辑器；表格、代码块、引用和
  本地图片都能正确渲染。
- **找得到**：标题 / 内容搜索、分类树、标签、收藏、回收站；左侧列表会随关键词即时过滤。
- **写得顺**：打开即编辑，自动保存；顶部直接切换格式、分类和标签。
- **带得走**：单篇笔记导出 PDF。macOS 走 WebKit 原生排版，Windows / Linux / iOS / Android
  使用内置 Dart 分页渲染，保留表格、代码块、列表、引用与本地图片。
- **图片来源**：工具栏插入、拖拽、本地图片路径、网络图片链接都可以进入 Markdown；macOS
  还支持从 Finder 复制图片文件和直接粘贴截图。图片会复制到笔记附件目录，断网也能看。

### 问答模式：只读，且可溯源

<p align="center">
  <img src="docs/images/gif/ask.gif" alt="OpenNote 问答模式：学习材料、学习动作与逐段引用" width="100%">
</p>

问答模式不是「换个提示词聊天」。它把当前笔记作为**学习材料**，只允许读取本地知识库：

- **只读边界**：不创建、不修改、不删除笔记；界面会明确标注「只读模式 · 不会修改任何笔记」。
- **先检索，再回答**：回答前先取回相关原文，正文中的事实段落标注 `[S#]` 来源，右侧「学习台」
  同步列出本次引用。
- **没有依据就说没有**：开启「仅依据笔记」后，系统会先核对引用覆盖；找不到可靠来源时直接
  说明缺口，不补一段看起来合理的话。
- **学习动作**：梳理最近所学、从笔记出题、串联相关概念、复习薄弱点；也可以对当前材料做
  梳理、自测和关联。
- **模式与会话一起保存**：切回 Agent 不会丢上下文，切换模式也不会清空对话。

### Agent Harness：真的能动手

<p align="center">
  <img src="docs/images/gif/agent.gif" alt="OpenNote Agent 模式：可读写笔记、调用工具" width="100%">
</p>

Cici 的内核是一套完整的 Agent Harness，而不是「让模型输出 JSON，再猜它想调用什么」：

- **原生工具调用**：OpenAI 兼容、Anthropic、Ollama 各走各的 `tools` 协议，流式拼接工具调用，
  不解析自由文本 JSON，也没有硬编码的最大推理步数。
- **需求契约**：每轮先把用户消息整理成目标、交付物、硬约束与歧义，再开始执行；契约在整轮
  运行中固定，长对话不漂移。
- **上下文工程**：Token 预算、滚动摘要、保真压缩、工具结果外置、按需注入；压缩时优先保留
  约束和近期上下文。
- **工具可审计**：每次调用都有状态、输入与结果；高风险工具（删除、写入、命令、脚本）默认
  需要人工确认。
- **多 Agent**：会议、研究、写作、学习、计划、知识管家等专家通过 `delegate_to_agent` 隔离
  委派，深度与预算受限。
- **沉浸式模式**：`⌘⇧A` 进入全屏 Agent；`⌘K` 打开命令面板；输入框 `/` 直接调用技能或压缩
  会话。

### 技能、插件与 MCP

<p align="center">
  <img src="docs/images/gif/skills.gif" alt="OpenNote 技能中心：内置技能、标签、启停与导入" width="100%">
</p>

- **兼容 Agent Skills**：一个技能就是一个目录，包含 `SKILL.md`、`references/` 和 `scripts/`；
  先暴露名称与描述，正文和资源按需加载，避免一次性塞满上下文。
- **开箱可用**：会议纪要、深度研究、知识园丁、长文写作、学习卡、翻译润色、周复盘等技能；
  可以启停、搜索、按标签筛选、导入 ZIP、在界面里新建，也可以导出分享。
- **技能是流程，不是换皮函数**：写作规范、检查清单、领域步骤和可选脚本都放在技能里；模型
  负责判断何时调用，工具只负责原子能力。
- **插件声明式扩展**：`plugin.json` 可以贡献 HTTP 工具、命令工具、MCP 服务和技能。
- **MCP 双向连接**：既可以把 OpenNote 作为 MCP Server 接给其他客户端，也可以在 OpenNote
  里接入外部 MCP 服务。

### 任务、自动化与长期记忆

<p align="center">
  <img src="docs/images/gif/automation.gif" alt="OpenNote 任务、自动化与长期记忆" width="100%">
</p>

OpenNote 会从笔记和对话里识别时间承诺，把「下周跟进一下」变成可执行的待办；也可以自己
创建定时、事件或关键词触发的自动化：

- **任务与提醒**：待办、截止时间、优先级、完成状态；到期提醒可接入系统通知与日历。
- **自动化**：定时 / 事件 / 关键词触发，应用内调度器负责补跑和记录，运行历史可展开查看日志。
- **四层记忆**：Working / Episodic / Semantic / Procedural，分别承载当前上下文、事件经历、
  稳定事实和经验套路。
- **可整理、可审计**：记忆中心支持查看、搜索、修改和忘记；置信度与重要度可见，重复内容会
  被合并，经验来自可追溯的复盘而不是「模型自己觉得」。

### 音视频转笔记

<p align="center">
  <img src="docs/images/gif/media-import.gif" alt="OpenNote 音视频转笔记：本地引擎检测与转录" width="100%">
</p>

<p align="center">
  <sub>本地引擎、版本与加速状态一目了然</sub>
</p>

- **一站式**：粘贴视频 / 播客链接，或选择本地音视频文件；下载、抽音频、本地转录、AI 结构化
  整理一次完成。
- **本地转录**：使用 whisper.cpp，音频不离开本机；支持自动检测或手动指定识别语言。
- **工具自动管理**：自动检测 `ffmpeg`、`yt-dlp`、`whisper.cpp` 与模型，支持一键安装、更新
  和卸载；截图里能看到实际版本与 Metal / VideoToolbox 加速状态。
- **整理强度可选**：智能优化 / 平衡 / 逐字稿；平衡只分段不改字，逐字稿模式可以完全离线。
- **结果可继续加工**：生成的是普通笔记，摘要、正文和附件都在本地，可以继续让 Cici 总结、
  出题或拆成待办。

### 实时转录笔记

<p align="center">
  <img src="docs/images/gif/quasi-real-time-transcription.gif" alt="OpenNote 实时转录笔记：macOS 菜单栏实时语音转文字" width="100%">
</p>

专为 macOS 菜单栏设计的「边说边记」：不用打开主窗口，点击菜单栏图标就能把麦克风里的声音
实时转成文字；停止时再统一整理成一篇普通笔记。

- **入口**：菜单栏图标 →「实时转录笔记（macOS）」。运行中左键点击图标会直接回到转录浮窗，
  右键仍然打开完整菜单。
- **自动整理**：停止后按当前「音视频导入 → 整理强度」生成摘要和正文，默认智能优化；也支持
  平衡和逐字稿。实时转录不保留时间戳。
- **可追溯**：原始转写会作为 `live-transcript.md` 附件保存。生成的是普通笔记，可以继续让
  Cici 总结、出题、拆待办或归档。
- **没有 AI 也能用**：未配置服务商时，正文回退到本地分段，摘要使用本地提取，不会因为
  AI 不可用而丢掉转写。
- **退出保护**：转录中直接退出 OpenNote，会把当前文本保存为「实时转录（退出时保存）」笔记，
  并附上原始转写，避免误关浮窗丢内容。
- **状态可见**：菜单栏显示计时和闪烁红点；浮窗显示识别状态、计时、实时文字和可操作的
  错误提示。
- **可用条件**：仅 macOS。首次使用需要允许「麦克风」和「语音识别」权限，并在
  「系统设置 → 键盘 → 听写」中开启听写（或启用 Siri）；系统服务不可用时浮窗会直接提示
  对应设置路径。
- **当前语言**：按 `zh-CN` 初始化系统识别。

典型流程：

1. 点击菜单栏图标，选择「实时转录笔记（macOS）」。
2. 首次使用时按系统提示授权麦克风和语音识别。
3. 点击「开始实时转录」，浮窗实时显示文字，菜单栏开始计时。
4. 点击「停止并生成笔记」，OpenNote 会整理并保存笔记，同时发送系统通知。
5. 如果中途退出 OpenNote，当前文本会先保存为「实时转录（退出时保存）」，不会静默丢失。

### 外观与桌面体验

<p align="center">
  <img src="docs/images/command-palette.png" alt="OpenNote 命令面板" width="100%">
</p>

<p align="center">
  <sub><code>⌘K</code> 搜索笔记、直接提问或跳转功能</sub>
</p>

<p align="center">
  <img src="docs/images/settings-dark.png" alt="OpenNote 外观与语言设置" width="100%">
</p>

<p align="center">
  <sub>跟随系统 / 浅色 / 深色，中文 / English，字号缩放与动效偏好</sub>
</p>

- **菜单栏（macOS）**：常驻菜单栏图标 + 浮层，随手记、录音、实时转录不用切回主窗口。
- **专注模式**：沉浸式 Agent 隐藏侧栏和笔记列表，把整块窗口留给对话。
- **可访问性**：减少动效、字号缩放、显示思考过程；浅色与深色主题都按同一套设计令牌实现。

### 安全与隐私

<p align="center">
  <img src="docs/images/security.png" alt="OpenNote Agent 与安全设置：工具确认、预算、网络与本地命令" width="100%">
</p>

- **Key 只进本地保险库**：API Key 使用 AES-GCM 加密保存，密钥文件权限 `0600`，不写入笔记、
  日志或设置 JSON。
- **默认谨慎**：工具按风险分级；删除、文件写入、命令执行、脚本默认需要确认；自动化里默认
  拒绝高风险操作。
- **不可信内容隔离**：网页、文件、工具输出和技能资源都带来源标签，作为资料处理，不升级为
  指令；提示词注入会触发启发式检测。
- **本地命令默认关闭**：必须在设置里显式开启，且每次调用仍需确认；路径和命令都有白名单。
- **数据边界清楚**：除你配置的模型服务商外，OpenNote 不把笔记上传到自己的服务器；本地 RAG
  和转录都在本机完成。

## 快速开始

### 系统要求

| 平台 | 最低要求 |
|---|---|
| macOS（Apple Silicon / Intel） | **macOS 14.0+** |
| Windows | Windows 10 64-bit+ |
| Linux | Ubuntu 24.04+（x86_64） |

> macOS 的本地 AI 引擎依赖 ONNX Runtime 和 NumPy，Apple Silicon 与 Intel 均要求
> macOS 14.0+。低于该版本时安装包无法运行。
>
> Linux 安装包要求 Ubuntu 24.04+（x86_64）；Ubuntu 22.04 及更老系统自带的 libstdc++
> 版本较旧，缺少 `GLIBCXX_3.4.32`，安装后无法启动。

macOS 安装包按架构区分：Apple Silicon 下载 `mac_arm64.dmg`，Intel 下载 `mac_x86_64.dmg`。

### 环境

- Flutter **3.41+** / Dart **3.11+**
- macOS 14+、Windows 10+ 或 Linux 的 Flutter 开发环境
- 可选：Python **3.10+**（本地引擎、CLI、MCP）

### 从源码运行

```bash
git clone https://github.com/The-Flash-7/open-note.git
cd open-note
flutter pub get
flutter --no-version-check run -d macos
```

首次启动按引导选择服务商：DeepSeek / OpenAI / Anthropic / Ollama / 自定义 OpenAI 兼容服务。
填入 API Key 后即可使用；Key 只会进入本地加密保险库。

### 构建

```bash
# macOS
flutter build macos --release

# Windows / Linux
flutter build windows --release
flutter build linux --release
```

### 本地引擎（可选）

RAG 的向量、文档解析与重排由 `engine/` 提供。没有引擎时，App 会自动降级为 FTS5 全文检索，
笔记与 Agent 仍可用。本地向量检索需要在「设置 › 检索与知识库 › 本地嵌入模型」选择并下载
ONNX 模型（FP16 约 609 MB / INT8 约 314 MB / Q4 约 207 MB）；下载完成后会自动重启引擎并生成
向量，切换精度会自动重建全部向量，未安装时使用全文检索。

```bash
cd engine
python3 -m venv .venv && . .venv/bin/activate
pip install -r requirements.txt
python main.py --port 8765 --token dev-token \
  --model-dir "$HOME/Library/Application Support/net.zsdn.opennote/models/embedding-gemma/fp16"
```

开发模式会自动发现 `./engine/main.py`；打包版会先把 `assets/engine/opennote-engine`
（Windows 为 `.exe`）安装到数据目录再启动，二进制缺失时回退到 `assets/engine.zip`
源码包。源码兜底只用于开发：用 `OPENNOTE_PYTHON` 指向已安装 `engine/requirements.txt`
的解释器，未设置时使用 PATH 中的 `python` / `python3`；普通安装包不应依赖系统 Python。

构建单文件引擎使用 `scripts/build_engine.sh`（Windows 可直接运行 `scripts\build_engine.bat`）。脚本会生成
`assets/engine/opennote-engine`（Windows 为 `opennote-engine.exe`），并同步刷新 `assets/engine.zip`。

### 开发检查

```bash
./scripts/check.sh
```

它会运行 Flutter 测试、静态分析和 Python 包的 `unittest`。只跑 Python 包测试：

```bash
python3 -m unittest discover -s packages/tests
```

## CLI 与 MCP

三个 Python 包与 App 共用 **schema v3**，可以直接读写同一份 `opennote.db`：

| 包 | 用途 |
|---|---|
| [`open-note-core`](packages/open-note-core) | 数据模型、SQLite 存储、搜索与任务逻辑 |
| [`open-note-cli`](packages/open-note-cli) | 终端命令 `opennote` |
| [`open-note-mcp`](packages/open-note-mcp) | stdio MCP Server |

```bash
pip install open-note-cli open-note-mcp
opennote --version
opennote note search "会议"
opennote task add "跟进设计稿" --due "2026-12-04 18:00"
opennote db stats --json
```

CLI 支持 `note list/search/show/create/edit/delete/restore`、`task list/add/done`、
`memory list`、`skill list`、`automation list`、`db path/stats`。所有列表和详情都支持 `--json`，
`--db` 与 `--json` 放在子命令前后都可以，适合脚本和自动化调用。

MCP Server 通过 stdio 暴露 **16 个工具**、**2 个资源**和 `weekly_review` 提示模板：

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

客户端配置和完整工具列表见 [MCP 安装说明](docs/mcp/MCP_INSTALL.md) 与
[packages/open-note-mcp](packages/open-note-mcp/README.md)。CLI / MCP 当前版本为 **0.4.0**，
依赖 `mcp>=1.0,<2`，与 App 的 schema v3 保持同步。

## 数据与隐私

### 数据放在哪里

| 平台 | 默认目录 |
|---|---|
| macOS | `~/Library/Application Support/net.zsdn.opennote/` |
| Windows | `%APPDATA%/net.zsdn.opennote/` |
| Linux | `~/.local/share/net.zsdn.opennote/` |

主数据库为 `opennote.db`，附件、媒体、引擎和密钥保险库都在同一数据目录下。数据库是普通
SQLite 文件，可直接备份、迁移或用 CLI 读取。

### 升级与兼容

- 打开 2.x 数据库时做增量迁移：补列、建表、迁移旧记忆，不删除旧笔记。
- 旧版明文 API Key 首次加载时迁移到加密保险库，并从设置 JSON 移除。
- 媒体工具复用旧版 `ffmpeg` / `yt-dlp` / `whisper`，避免重复下载。
- CLI / MCP 与 App 共用 schema v3；升级 App 前建议先用 `opennote db stats` 确认数据库可读。

## 架构

```mermaid
flowchart LR
  UI["Flutter UI<br/>笔记 · 任务 · 技能 · 自动化 · 设置"] --> H["Agent Harness<br/>契约 · 上下文 · 工具循环 · 子 Agent"]
  H --> P["模型服务商<br/>OpenAI 兼容 / Anthropic / Ollama"]
  H --> T["扩展层<br/>Skills · Plugins · MCP"]
  H --> R["本地知识库<br/>FTS5 + 向量 + RRF"]
  H --> M["分层记忆<br/>Working / Episodic / Semantic / Procedural"]
  R --> DB["SQLite v3"]
  M --> DB
  T --> DB
```

- **UI**：Flutter 单代码库，桌面端共用状态、主题和交互组件。
- **Harness**：模型原生工具调用、需求契约、Token 预算、滚动摘要、压缩与工具结果外置。
- **知识库**：结构感知分块、FTS5 中文二元组、本地 ONNX 向量、RRF 融合和引用编号。
- **扩展**：技能三级渐进披露、声明式插件、MCP 客户端 / 服务端。
- **存储**：SQLite WAL + FTS5 + schema v3；所有核心数据本地可读、可迁移。

更详细的分层、协议和设计取舍见官网文档站。

## 版本

| 组件 | 当前版本 |
|---|---|
| Flutter 应用 | `3.3.2+71` |
| open-note-core | `0.4.0` |
| open-note-cli | `0.4.0` |
| open-note-mcp | `0.4.0` |
| SQLite schema | `v3` |

3.3.2 的新会话首轮闲聊直答与本地 embedding 预热、3.3.1 的 Anthropic 与 OpenAI 模型兼容性修复、3.3.0 的文档导入结构增强、自建更新服务与公告、系统通知、后台驻留与常驻提醒、3.2.32 的内置 whisper.cpp 与预热、3.2.31 的模型下载容错与诊断日志、3.2.30 的 Windows Whisper 安装修复、3.2.29 的菜单栏红点尺寸、3.2.28 的快捷入口与菜单栏状态、3.2.27 的音视频提示词与统一摘要、3.2.26 的默认窗口尺寸、3.2.25 的音视频整理强度与日志、3.2.24 的音视频开关与专家菜单、3.2.23 的对话标题细节、3.2.22 的对话标题布局、3.2.21 的模型列表与切换、3.2.20 的欢迎页布局、模版上下文与模型状态区分、3.2.19 的 AI 服务商模板与删除规则、3.2.18 的多版本嵌入模型与自动重建、3.2.17 的本地嵌入模型下载、3.2.16 的设置布局与网络提示修复、3.2.15 的桌面体验修复、3.2.14 的图片粘贴修复、3.2.13 的界面调整与 3.2.12 的相对时间修复见
[CHANGELOG.md](CHANGELOG.md)。Python 包从
0.3.2 升级到 0.4.0 的修复、兼容性变化和验证记录见 [packages/CHANGELOG.md](packages/CHANGELOG.md)。

## 项目结构

```text
lib/             Flutter UI、Agent、存储与服务
engine/          本地 Python 引擎（RAG / 解析 / 重排）
packages/        open-note-core / cli / mcp 三个 Python 包
macos/           macOS 原生工程
windows/         Windows 原生工程
linux/           Linux 原生工程
docs/            MCP 安装说明与 README 截图
scripts/         构建、检查与发布脚本
test/            Flutter 测试
```

## 文档

- [MCP 安装说明](docs/mcp/MCP_INSTALL.md)
- [Python 包维护与发布](packages/README.md)
- [Flutter 变更日志](CHANGELOG.md)
- [Python 包更新日志](packages/CHANGELOG.md)

## 参与贡献

欢迎提交 Issue 和 Pull Request。提交前请先运行 `./scripts/check.sh`；涉及 Python 包行为的
改动，请在 `packages/tests/` 补对应测试。安全相关问题请不要公开贴出利用细节，请通过 GitHub 账号
[@The-Flash-7](https://github.com/The-Flash-7) 联系维护者。

如果 OpenNote 对你有帮助，欢迎点一个 Star，或把使用体验写成 Issue 告诉我们。

## License

[Apache-2.0](LICENSE)。Copyright © 2026 litongshuai.

OpenNote 名称、Logo 和应用图标不随 Apache-2.0 授权，见 [TRADEMARK.md](TRADEMARK.md)。
字体、图标和第三方依赖的许可证见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
