// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/widgets.dart';

/// Lightweight UI localization.
///
/// The app only translates interface copy, never note or chat content. Keys are
/// the Simplified Chinese source strings so new UI text degrades gracefully
/// instead of crashing when a translation is missing.
class AppLocalizations {
  AppLocalizations._();

  static bool isEnglish(BuildContext context) =>
      Localizations.maybeLocaleOf(context)?.languageCode == 'en';

  static String translate(BuildContext context, String source) =>
      translateForLanguage(
        Localizations.maybeLocaleOf(context)?.languageCode,
        source,
      );

  static const Map<String, String> _navigationEn = {"自动化": "Auto"};

  /// Sidebar labels that need a shorter English wording than the page title.
  ///
  /// The navigation tile is only 52 px wide, so "Automations" overflows it by a
  /// couple of pixels. Keep the full translation everywhere else and use the
  /// compact "Auto" label only in the navigation rail.
  static String translateNavigationLabel(BuildContext context, String source) =>
      translateNavigationLabelForLanguage(
        Localizations.maybeLocaleOf(context)?.languageCode,
        source,
      );

  static String translateNavigationLabelForLanguage(
    String? languageCode,
    String source,
  ) {
    if (languageCode == 'en') {
      final compact = _navigationEn[source];
      if (compact != null) return compact;
    }
    return translateForLanguage(languageCode, source);
  }

  /// Like [translate], for callers outside the widget tree. The menu-bar tray
  /// and its secondary panel engine do not share the main window's locale, so
  /// they pass the persisted language code explicitly.
  static String translateForLanguage(String? languageCode, String source) {
    if (source.isEmpty || languageCode != 'en') return source;
    final exact = _en[source];
    if (exact != null) return exact;
    final running = _runningStatus.firstMatch(source);
    if (running != null) {
      final label = _en[running[1]];
      if (label != null) return '$label…';
    }
    for (final rule in _rules) {
      final match = rule.pattern.firstMatch(source);
      if (match != null) return rule.build(match);
    }
    return source;
  }

  static const Map<String, String> _en = {
    "删除": "Delete",
    "取消": "Cancel",
    "关闭": "Close",
    "保存": "Save",
    "确认": "Confirm",
    "完成": "Done",
    "添加": "Add",
    "创建": "Create",
    "编辑": "Edit",
    "查看": "View",
    "返回": "Back",
    "导入": "Import",
    "卸载": "Uninstall",
    "安装": "Install",
    "新建": "New",
    "更多": "More",
    "刷新": "Refresh",
    "全部": "All",
    "收藏": "Favorite",
    "回收站": "Trash",
    "笔记": "Notes",
    "任务": "Tasks",
    "设置": "Settings",
    "技能": "Skills",
    "官方": "Official",
    "我的": "Mine",
    "只看启用": "Enabled only",
    "记忆层级": "Memory layer",
    "记忆类型": "Memory type",
    "扩展": "Extensions",
    "记忆": "Memory",
    "自动化": "Automations",
    "清空": "Clear",
    "忽略": "Dismiss",
    "允许本次": "Allow once",
    "始终允许": "Always allow",
    "拒绝": "Deny",
    "记住": "Remember",
    "停止": "Stop",
    "发送": "Send",
    "详情": "Details",
    "名称": "Name",
    "标题": "Title",
    "内容": "Content",
    "协议": "Protocol",
    "配置": "Configure",
    "工作": "Work",
    "事件": "Event",
    "习惯": "Habit",
    "约束": "Constraint",
    "画像": "Profile",
    "偏好": "Preference",
    "事实": "Fact",
    "人物": "Person",
    "项目": "Project",
    "经验": "Procedural",
    "语义": "Semantic",
    "情景": "Episodic",
    "待办": "To-do",
    "低": "Low",
    "普通": "Normal",
    "高": "High",
    "高优先级": "High priority",
    "今天": "Today",
    "明天": "Tomorrow",
    "昨天": "Yesterday",
    "未分类": "Uncategorized",
    "代码": "Code",
    "纯文本": "Plain text",
    "新建笔记": "New note",
    "新建任务": "New task",
    "新建技能": "New skill",
    "新建自动化": "New automation",
    "添加记忆": "Add memory",
    "保存指令": "Save instructions",
    "保存并继续": "Save and continue",
    "开始转录并生成笔记": "Transcribe and create note",
    "再导入一个": "Import another",
    "打开笔记": "Open note",
    "稍后查看": "View later",
    "返回修改": "Back",
    "已取消": "Cancelled",
    "当前使用": "Active",
    "默认模型": "Default model",
    "切换模型": "Switch model",
    "切换专家": "Switch expert",
    "模型列表": "Models",
    "从服务商拉取": "Fetch from provider",
    "选择默认模型": "Choose a default model",
    "当前": "Current",
    "手动添加模型 ID，例如 deepseek-flash": "Add a model ID, e.g. deepseek-flash",
    "还没有模型。点「从服务商拉取」，或在下面手动添加模型 ID。":
        "No models yet. Fetch them from the provider, or add a model ID below.",
    "接口地址": "Endpoint URL",
    "Base URL": "Base URL",
    "API Key": "API Key",
    "设为当前": "Set active",
    "拉取模型": "Fetch models",
    "测试连接": "Test connection",
    "处理中…": "Working…",
    "已保存": "Saved",
    "保存中…": "Saving…",
    "未命名笔记": "Untitled note",
    "暂无内容": "No content",
    "刚刚": "Just now",
    "无截止时间": "No due date",
    "今天 ": "Today ",
    "更多筛选": "More filters",
    "刷新列表": "Refresh list",
    "加载中…": "Loading…",
    "正在加载…": "Loading…",
    "搜索标题、内容…": "Search title or content…",
    "搜索技能…": "Search skills…",
    "搜索记忆…": "Search memories…",
    "搜索笔记、任务、对话…": "Search notes, tasks and chats…",
    "搜索笔记，或输入命令…": "Search notes or type a command…",
    "搜索笔记 · 提问或 > 命令": "Search notes · ask or type >",
    "打开搜索与命令面板": "Open search & commands",
    "搜索笔记，或输入 > 执行命令…": "Search notes, or type > for a command…",
    "搜索笔记，或直接输入问题交给 Cici…": "Search notes, or ask Cici a question…",
    "输入命令名，例如「新建」「设置」…": "Type a command, e.g. New note or Settings…",
    "直接输入关键词搜索笔记；输入 > 只筛选命令。":
        "Type keywords to search notes; type > to filter commands only.",
    "输入关键词搜索笔记；直接提问交给 Cici；输入 > 只筛选命令。":
        "Search with keywords, ask Cici directly, or type > for commands only.",
    "进入沉浸式 Agent 模式并开始执行": "Open immersive Agent mode and start working",
    "命令": "Commands",
    "命令模式": "Command mode",
    "切换到浅色主题": "Switch to light theme",
    "切换到深色主题": "Switch to dark theme",
    "代码编辑器 · 等宽字体 · 预览带语法高亮":
        "Code editor · monospace · syntax-highlighted preview",
    "纯文本编辑器 · 不解析 Markdown": "Plain-text editor · Markdown is not parsed",
    "在此粘贴或编写代码…  预览会按语言高亮":
        "Paste or write code…  Preview highlights by language",
    "开始输入纯文本…  不会解析 Markdown 语法":
        "Start typing plain text…  Markdown syntax is ignored",
    "分类管理": "Manage categories",
    "分类用来归档笔记，可以多级嵌套；删除父分类会影响它的全部子分类。":
        "Categories archive notes and can be nested. Deleting a parent also affects its children.",
    "新建分类": "New category",
    "新分类会作为子分类归档笔记。": "The new category will be created as a child category.",
    "分类名称": "Category name",
    "重命名分类": "Rename category",
    "分类操作": "Category actions",
    "新建子分类": "New subcategory",
    "删除分类": "Delete category",
    "删除分类？": "Delete category?",
    "还没有分类": "No categories yet",
    "创建第一个分类，之后可以在笔记列表按分类筛选":
        "Create your first category, then filter notes by it",
    "按分类筛选": "Filter by category",
    "全部分类": "All categories",
    "管理分类…": "Manage categories…",
    "释放笔记分类": "Keep notes, remove category",
    "删除笔记并删分类": "Delete notes and category",
    "分类": "Category",
    "任务标题": "Task title",
    "详情（可选）": "Details (optional)",
    "输入标签名": "Tag name",
    "笔记标题": "Note title",
    "给 Cici 的指令": "Instruction for Cici",
    "一句话说明": "One-line description",
    "适用场景（可选）": "When to use (optional)",
    "技能正文": "Skill body",
    "技能名": "Skill name",
    "默认提前提醒": "Default lead time",
    "嵌入来源": "Embedding source",
    "整理强度": "Detail level",
    "保留时间戳": "Keep timestamps",
    "启用长期记忆": "Enable long-term memory",
    "启用语义检索": "Enable semantic search",
    "本地引擎": "Local engine",
    "混合排序（BM25 + 向量）": "Hybrid ranking (BM25 + vectors)",
    "LLM 重排": "LLM reranking",
    "通知与日历": "Notifications & calendar",
    "音视频导入": "Media import",
    "音视频转笔记": "Media to note",
    "数据与用量": "Data & usage",
    "检索与知识库": "Retrieval & knowledge",
    "Agent 与安全": "Agent & safety",
    "AI 服务": "AI services",
    "通用": "General",
    "关于": "About",
    "关于 OpenNote": "About OpenNote",
    "记忆中心": "Memory center",
    "技能中心": "Skill center",
    "任务与提醒": "Tasks & reminders",
    "扩展与插件": "Extensions & plugins",
    "插件目录": "Plugin folder",
    "安装插件": "Install plugin",
    "安装 .zip 插件包": "Install .zip plugin",
    "自定义服务": "Custom service",
    "添加自定义提供商": "Add custom provider",
    "未配置 Key": "No key configured",
    "能力检查": "Capability check",
    "主题": "Theme",
    "跟随系统": "System",
    "浅色": "Light",
    "深色": "Dark",
    "界面语言": "Language",
    "简体中文": "简体中文",
    "繁體中文": "繁體中文",
    "English": "English",
    "Русский": "Русский",
    "字号缩放": "Font scale",
    "减少动效": "Reduce motion",
    "显示思考过程": "Show reasoning",
    "打开记忆中心": "Open memory center",
    "清空记忆": "Clear memories",
    "清空所有记忆？": "Clear all memories?",
    "重建索引": "Rebuild index",
    "重建检索索引": "Rebuild search index",
    "复制设置备份": "Copy settings backup",
    "打开数据目录": "Open data folder",
    "数据目录已复制到剪贴板": "Data folder copied to clipboard",
    "设置备份已复制（不含 API Key）": "Settings backup copied (without API keys)",
    "累计": "Total",
    "次运行": "runs",
    "数据目录": "Data folder",
    "已获得日历权限": "Calendar access granted",
    "未获得权限，或当前平台不支持": "No permission, or unsupported on this platform",
    "请求系统日历权限": "Request calendar access",
    "当前平台支持系统日历": "This platform supports the system calendar",
    "当前平台将使用 .ics/应用内提醒": "This platform uses .ics/in-app reminders",
    "系统日历/提醒": "System calendar/reminders",
    "导出 .ics": "Export .ics",
    "仅应用内": "In-app only",
    "启用提醒": "Enable reminders",
    "启用硬件加速": "Enable hardware acceleration",
    "自动安装引擎工具": "Auto-install engine tools",
    "不使用": "Do not use",
    "本地转录与格式化偏好；首次使用会自动安装所需引擎。":
        "Local transcription and formatting preferences. Required tools are installed on first use.",
    "把笔记里的承诺变成系统提醒与日历事件。":
        "Turn commitments in notes into system reminders and calendar events.",
    "任务到点时发送系统通知": "Send a system notification when a task is due",
    "从浏览器导入 Cookie（用于需要登录的网站）":
        "Import browser cookies (for sites that require login)",
    "缺少 ffmpeg / yt-dlp / whisper.cpp 时尝试自动补齐":
        "Try to install missing ffmpeg / yt-dlp / whisper.cpp",
    "自动检测 Metal / CUDA / VideoToolbox 等":
        "Detect Metal / CUDA / VideoToolbox automatically",
    "在转写结果中标注时间点，便于回看": "Mark timestamps in transcripts for easy review",
    "本地嵌入优先；不可用时自动降级为全文检索":
        "Prefer local embeddings; fall back to full-text search",
    "对候选片段做一次模型重排；更准但更耗 token":
        "Rerank candidates with the model; more accurate but uses more tokens",
    "使用 RRF 融合关键词与语义结果": "Fuse keyword and semantic results with RRF",
    "从对话中提取稳定偏好与事实，并在相关任务中召回":
        "Extract stable preferences and facts from chats and recall them when relevant",
    "分层记忆让 Cici 逐渐了解你的偏好、项目与经验。":
        "Layered memory helps Cici learn your preferences, projects and experience.",
    "写入方式": "Write mode",
    "自动整理": "Automatic",
    "写入前确认": "Confirm before writing",
    "不写入": "Do not write",
    "每轮最多召回": "Recall limit per turn",
    "回答时引用片段数": "Citations per answer",
    "单次运行最大轮数": "Max turns per run",
    "单次运行 Token 预算": "Token budget per run",
    "自动压缩上下文": "Auto-compact context",
    "启用子 Agent": "Enable sub-agents",
    "自动识别时间承诺": "Detect time commitments",
    "允许网络工具": "Allow network tools",
    "允许本地命令执行": "Allow local commands",
    "用户自定义指令": "Custom instructions",
    "工具确认策略": "Tool approval policy",
    "高风险操作确认": "Confirm high-risk actions",
    "所有写操作确认": "Confirm all writes",
    "从不确认（谨慎）": "Never confirm (risky)",
    "长对话中保留约束与近况，压缩早期内容":
        "Keep constraints and recent context; compact earlier turns",
    "把研究、会议、写作等任务分派给专家角色":
        "Delegate research, meetings and writing to specialist agents",
    "从笔记与对话中发现待办/会议，先询问再创建":
        "Find to-dos and meetings in notes and chats; ask before creating",
    "网页读取与联网搜索；内容会标记为不可信数据":
        "Read web pages and search online; content is marked untrusted",
    "极高风险，仅在你明确需要时开启；每次调用仍需确认":
        "Very high risk. Enable only when needed; every call still requires approval",
    "例如：回答时先给结论；不要使用「赋能/抓手」这类词…":
        "e.g. Lead with the conclusion; avoid buzzwords…",
    "控制运行时预算、工具权限与自动化行为。":
        "Control runtime budgets, tool permissions and automation behavior.",
    "混合检索负责回答「我的笔记里有没有…」这类问题。":
        "Hybrid retrieval answers questions like “do my notes mention…”",
    "本地引擎未运行：将自动降级为全文检索。可运行 scripts/build_engine.sh 或安装 engine/requirements.txt。":
        "Local engine is not running. Falling back to full-text search. Run scripts/build_engine.sh or install engine/requirements.txt.",
    "本地引擎运行中 · 向量检索可用": "Local engine running · vector search available",
    "已重建": "Rebuilt",
    "正在重建索引…": "Rebuilding index…",
    "篇笔记的索引": "notes indexed",
    "所有笔记与索引都在本地；这里可以查看用量与维护数据。":
        "All notes and indexes stay local. Inspect usage and maintenance data here.",
    "模型是所有 Agent 能力的基础。API Key 使用本地 AES-GCM 加密保险库保存，不会写入笔记或日志。":
        "Models power every Agent capability. API keys are stored in a local AES-GCM vault and never written to notes or logs.",
    "Agent 依赖模型的原生工具调用能力。若某模型不支持 tools，":
        "Agents rely on native tool calling. If a model does not support tools,",
    "在复杂任务中可能无法执行笔记操作；可尝试更换模型或服务商。":
        "complex tasks may not be able to modify notes. Try another model or provider.",
    "外观、语言与阅读体验。": "Appearance, language and reading experience.",
    "降低界面过渡与流式动画的幅度": "Reduce transition and streaming animation",
    "在助手回复中展示模型的推理摘要（若服务商提供）":
        "Show a reasoning summary in replies when the provider supports it",
    "把笔记里的承诺变成可执行的下一步": "Turn commitments in notes into actionable next steps",
    "把可复用的领域工作流交给 Cici；技能按需加载，不占用日常上下文":
        "Give Cici reusable domain workflows. Skills load on demand and do not consume everyday context.",
    "技能是一套可复用的工作流；正文只在需要时加载。":
        "A skill is a reusable workflow. Its body loads only when needed.",
    "用声明式清单接入 HTTP/命令工具、MCP 服务与技能":
        "Add HTTP/command tools, MCP servers and skills with a declarative manifest.",
    "插件可以贡献 HTTP/命令工具、MCP 服务或技能。\n安装前会展示权限清单。":
        "Plugins can provide HTTP/command tools, MCP servers or skills.\nPermissions are shown before installation.",
    "智能笔记 Agent Harness · 本地优先": "Smart note Agent Harness · Local-first",
    "Agent Harness · 本地优先 · 可扩展": "Agent Harness · Local-first · Extensible",
    "OpenNote 把笔记、检索、记忆、任务与自动化交给一个可审计的 Agent Harness。":
        "OpenNote puts notes, retrieval, memory, tasks and automation behind an auditable Agent Harness.",
    "模型通过原生工具调用操作本地数据；高风险动作需要你的确认。":
        "Models operate on local data through native tool calls. High-risk actions need your approval.",
    "开源许可：Apache-2.0": "Open source: Apache-2.0",
    "支持任意 OpenAI 兼容接口或 Anthropic 接口。":
        "Works with any OpenAI-compatible or Anthropic endpoint.",
    "支持 OpenAI 兼容、OpenAI Responses 或 Anthropic 接口。":
        "Works with OpenAI-compatible, OpenAI Responses or Anthropic endpoints.",
    "OpenAI 兼容（/chat/completions）": "OpenAI compatible (/chat/completions)",
    "OpenAI Responses（/responses）": "OpenAI Responses (/responses)",
    "OpenAI 兼容": "OpenAI compatible",
    "OpenAI Responses": "OpenAI Responses",
    "连接成功，模型可用": "Connected. Model is available.",
    "连接未通过：请检查地址、Key 或模型名":
        "Connection failed. Check the URL, key or model name.",
    "没有拉到模型列表，请检查服务商是否支持 /models":
        "No models returned. Check whether the provider supports /models.",
    "拉取模型失败": "Failed to fetch models",
    "尚未选择模型": "No model selected",
    "选择模型": "Select model",
    "显示名称": "Display name",
    "本地 Ollama 可留空": "Leave empty for local Ollama",
    "例如：DeepSeek": "e.g. DeepSeek",
    "请填写接口地址与模型": "Enter an endpoint and model",
    "请填写 API Key，或选择 Ollama 本地模型":
        "Enter an API key or choose a local Ollama model",
    "删除这个提供商？": "Delete this provider?",
    "配置与本地保存的 Key 将被删除。":
        "Its configuration and locally stored key will be deleted.",
    "已安装": "Installed",
    "未安装": "Not installed",
    "安装中…": "Installing…",
    "已启用": "Enabled",
    "内置": "Built-in",
    "插件": "Plugin",
    "资源": "Resources",
    "打开目录": "Open folder",
    "删除技能？": "Delete skill?",
    "技能目录与资源将被删除。": "The skill folder and resources will be deleted.",
    "已安装技能": "Installed skill",
    "技能已创建": "Skill created",
    "把常用流程写成技能": "Turn common workflows into skills",
    "导入一个技能包，或把常用流程写成技能":
        "Import a skill package, or turn a common workflow into a skill",
    "删除任务？": "Delete task?",
    "任务已创建": "Task created",
    "还没有完成的任务": "No completed tasks yet",
    "没有待办任务": "No open tasks",
    "从笔记里提取承诺，或手动创建一个任务":
        "Extract commitments from notes, or create a task manually",
    "来源笔记": "Source note",
    "设置截止时间": "Set due date",
    "优先级": "Priority",
    "保存后会尽量同步到系统提醒/日历；也可以在设置中关闭。":
        "Saves will sync to system reminders/calendar when possible. You can disable this in Settings.",
    "自动化已创建": "Automation created",
    "自动化已执行": "Automation executed",
    "删除自动化？": "Delete automation?",
    "事件：": "Event:",
    "关键词：": "Keywords:",
    "手动触发": "Manual trigger",
    "立即运行": "Run now",
    "下次运行：": "Next run:",
    "已运行": "Ran",
    "到点后 Cici 会自动执行这条指令，并把结果留在对话/笔记里。":
        "Cici runs this instruction on schedule and leaves the result in the chat or notes.",
    "每天": "Daily",
    "每周指定日": "Weekly",
    "当前版本支持定时指令；事件触发与更复杂的条件将在后续版本开放。":
        "This version supports scheduled instructions. Event triggers and more complex conditions are coming later.",
    "删除对话": "Delete chat",
    "删除对话？": "Delete chat?",
    "这段对话及其消息将被删除。": "This chat and its messages will be deleted.",
    "新的对话": "New chat",
    "新对话": "New chat",
    "历史对话": "Chat history",
    "选择专家": "Choose a specialist",
    "问答": "Ask",
    "工具": "Tools",
    "思考过程": "Reasoning",
    "已思考": "Thought",
    "正在生成…": "Generating…",
    "正在处理…": "Working…",
    "用户中止": "Stopped by user",
    "正在参考：": "Referencing:",
    "参考《": "Reference: “",
    "问点什么，/ 调用命令，或让 Cici 帮你操作笔记…":
        "Ask anything, / for commands, or let Cici work on your notes…",
    "Enter 发送 · Shift+Enter 换行": "Enter to send · Shift+Enter for a new line",
    "Hi，我是 Cici": "Hi, I'm Cici",
    "你的笔记 Agent。可以帮你找、读、整理、连接，\n也能记住你的偏好并主动跟进。":
        "Your note Agent. I can find, read, organize and connect your notes,\nremember your preferences and follow up proactively.",
    "总结当前笔记": "Summarize note",
    "找相关笔记": "Find related",
    "整理会议纪要": "Meeting notes",
    "生成待办": "Extract to-dos",
    "问答：以只读模式访问本地笔记，严格溯源引用，适合学习、查资料与深入研究":
        "Ask: read-only access to local notes, strict source citations, for learning, research and deep dives",
    "Agent：可读写笔记、任务和文件，适合执行任务":
        "Agent: read-write access to notes, tasks and files, for getting things done",
    "问答模式只读：不会修改你的笔记": "Ask mode is read-only: your notes won't be changed",
    "Agent 可读写笔记、任务和文件；执行前会先说明计划":
        "Agent can edit notes, tasks and files; it explains its plan before acting",
    "可读写 · 工具": "Read-write · Tools",
    "只读": "Read-only",
    "核对引用后显示": "Shown after citation check",
    "仅依据笔记": "Notes only",
    "笔记优先": "Notes first",
    "仅依据笔记：不使用模型自身知识；核对引用后整段显示，笔记没写到就说明缺口":
        "Notes only: no model knowledge. The answer appears after citations are checked; gaps in your notes are called out.",
    "笔记优先：笔记没覆盖时，允许通用知识并明确标注；点一下改成仅依据笔记":
        "Notes first: general knowledge is allowed and labeled when your notes don't cover it. Click to switch to notes only.",
    "今天想弄懂什么？": "What would you like to understand today?",
    "只读模式 · 不会修改任何笔记": "Read-only mode · Your notes stay untouched",
    "学习动作": "Study actions",
    "学习材料": "Study material",
    "参考中": "Attached",
    "未参考": "Not attached",
    "本轮会把这篇笔记放进上下文": "This note will be included in this turn's context",
    "本轮不自动带上这篇笔记": "This note won't be attached automatically",
    "正在读你的笔记": "Reading your notes",
    "学习台": "Study desk",
    "打开一篇笔记，或直接提问。": "Open a note, or just ask.",
    "本次来源": "Sources this turn",
    "提问后会在这里列出引用。": "Citations will appear here after you ask.",
    "打开这篇笔记": "Open this note",
    "打开引用片段": "Open cited passage",
    "基于当前对话": "based on this conversation",
    "就你的笔记提问，我会引用原文…": "Ask about your notes; I'll quote the source…",
    "问答 · 只读本地笔记 · Enter 发送": "Ask · read-only local notes · Enter to send",
    "材料": "Material",
    "当前笔记": "the current note",
    "梳理这篇": "Outline this note",
    "自测": "Quiz me",
    "关联概念": "Connect concepts",
    "讲浅一点": "Simplify",
    "举个例子": "Give an example",
    "考考我": "Test me",
    "梳理最近所学": "Review recent learning",
    "从笔记出题": "Quiz from notes",
    "串联相关概念": "Map related concepts",
    "复习薄弱点": "Review weak spots",
    "严格模式已拦下 · 没有笔记引用": "Strict mode blocked · no note citations",
    "本轮无需引用": "No citations needed this turn",
    "未标注笔记引用": "No note citations marked",
    "严格模式会核对回答里的 [S#]：没有非弱相关的笔记来源时，整段替换为缺口说明。":
        "Strict mode checks every [S#] in the answer: without a non-weak note source, the whole section is replaced with a gap note.",
    "回答里的 [S#] 会与上方来源核对；无效编号会被移除。":
        "Every [S#] in the answer is checked against the sources above; invalid markers are removed.",
    "出题、判题、时间或目录枚举等非事实性回合不强制引用；解释依据时仍会标来源。":
        "Quizzes, grading, time and list-style turns don't require citations; evidence is still sourced when explaining.",
    "帮我总结当前打开的这篇笔记，提炼核心观点和下一步行动。":
        "Summarize the open note and extract key points and next actions.",
    "帮我找出与当前笔记主题相关的其他笔记，并说明关联。":
        "Find other notes related to this one and explain the connections.",
    "把当前笔记整理成会议纪要，提取决议、待办和未决问题。":
        "Turn this note into meeting notes with decisions, action items and open questions.",
    "从当前笔记中提取可以执行的待办事项，并询问我要不要加入任务。":
        "Extract actionable to-dos from this note and ask whether to add them as tasks.",
    "日历事件": "Calendar event",
    "提醒": "Reminder",
    "发现一个": "Found a",
    "添加到任务": "Add to tasks",
    "需要你的确认": "Needs your approval",
    "已添加到任务": "Added to tasks",
    "这条待办已经在任务列表里了": "This to-do is already on your list",
    "Cici 想记住": "Cici wants to remember",
    "条信息": "items",
    "已写入长期记忆": "Saved to long-term memory",
    "已更新": "Updated",
    "条长期记忆": "long-term memories",
    "退出沉浸模式": "Exit immersive mode",
    "切换沉浸模式": "Toggle immersive mode",
    "沉浸式 Agent 模式": "Immersive Agent mode",
    "收起": "Collapse",
    "清空回收站？": "Empty trash?",
    "回收站中的笔记将被永久删除，无法恢复。":
        "Notes in the trash will be permanently deleted and cannot be recovered.",
    "永久删除": "Delete permanently",
    "回收站已清空": "Trash emptied",
    "清空回收站": "Empty trash",
    "回收站是空的": "Trash is empty",
    "没有找到相关笔记": "No matching notes",
    "还没有笔记": "No notes yet",
    "删除的笔记会先放在这里": "Deleted notes appear here first",
    "试试其他关键词，或让 Cici 帮你找": "Try another keyword, or ask Cici to find it",
    "写下第一条想法，或让 Cici 帮你整理": "Write your first idea, or let Cici organize it",
    "加载失败": "Failed to load",
    "选择一篇笔记开始": "Select a note to start",
    "从左侧选择，或新建一篇笔记": "Choose one on the left, or create a note",
    "取消收藏": "Remove favorite",
    "取消置顶": "Unpin",
    "置顶": "Pin",
    "创建副本": "Duplicate",
    "复制 Markdown": "Copy Markdown",
    "移到回收站": "Move to trash",
    "标签": "Tag",
    "加粗": "Bold",
    "斜体": "Italic",
    "无序列表": "Bullet list",
    "有序列表": "Numbered list",
    "任务清单": "Task list",
    "引用": "Quote",
    "代码块": "Code block",
    "链接": "Link",
    "插入图片": "Insert image",
    "分栏": "Split",
    "预览": "Preview",
    "预览模式": "Preview mode",
    "开始写点什么…  支持 Markdown、粘贴/拖入图片、⌘S 保存":
        "Start writing… Markdown, paste/drag images and ⌘S are supported",
    "预览会显示在这里": "Preview appears here",
    "移到回收站？": "Move to trash?",
    "已移到回收站": "Moved to trash",
    "已创建副本": "Duplicate created",
    "Markdown 已复制": "Markdown copied",
    "内容已复制": "Content copied",
    "复制内容": "Copy content",
    "添加标签": "Add tag",
    "插入图片失败": "Failed to insert image",
    "图片已保存到本地附件": "Image saved to local attachments",
    "网络图片已保存到本地附件": "Web image saved to local attachments",
    "粘贴失败": "Paste failed",
    "暂只支持拖入图片": "Only images can be dropped for now",
    "还没有长期记忆": "No long-term memories yet",
    "和 Cici 多聊几次，或手动添加你的偏好与项目背景":
        "Chat with Cici a few times, or add your preferences and project context manually",
    "忘记这条记忆？": "Forget this memory?",
    "删除后 Cici 将不再使用它。": "Cici will stop using it after deletion.",
    "记忆已保存": "Memory saved",
    "重要": "Importance",
    "置信": "Confidence",
    "忘记": "Forget",
    "编辑记忆": "Edit memory",
    "还没有安装插件": "No plugins installed yet",
    "卸载插件？": "Uninstall plugin?",
    "相关工具、MCP 进程与技能将被移除。":
        "Its tools, MCP processes and skills will be removed.",
    "贡献": "Provides",
    "权限": "Permissions",
    "未声明额外权限": "No extra permissions declared",
    "插件清单": "Plugin manifest",
    "异常": "Error",
    "切换主题": "Toggle theme",
    "关闭命令面板": "Close command palette",
    "进入沉浸式 Agent 模式": "Enter immersive Agent mode",
    "打开 Cici 助手": "Open Cici",
    "打开回收站": "Open trash",
    "快捷操作": "Quick actions",
    "操作": "Action",
    "没有找到结果": "No results",
    "选择": "Select",
    "打开": "Open",
    "OpenNote 命令面板": "OpenNote command palette",
    "领域工作流，按需加载": "Domain workflows, loaded on demand",
    "HTTP 工具、MCP 服务、技能包": "HTTP tools, MCP servers and skill packages",
    "Cici 对你的长期理解": "What Cici understands about you",
    "按计划或事件运行 Agent": "Run the Agent on a schedule or event",
    "AI 服务、检索、安全与数据": "AI services, retrieval, safety and data",
    "管理 Agent 的能力、记忆与扩展":
        "Manage the Agent's capabilities, memory and extensions",
    "复制代码": "Copy code",
    "代码已复制": "Code copied",
    "图片": "Image",
    "图片无法加载": "Image failed to load",
    "图片无法加载：": "Image failed to load:",
    "M月d日": "MMM d",
    "yyyy年M月d日": "MMM d, yyyy",
    "周一": "Mon",
    "周二": "Tue",
    "周三": "Wed",
    "周四": "Thu",
    "周五": "Fri",
    "周六": "Sat",
    "周日": "Sun",
    "所有笔记": "All notes",
    "智能笔记 Agent Harness": "Smart note Agent Harness",
    "让笔记不只是被保存，\n而是被理解、连接和执行。":
        "Notes shouldn't just be saved.\nThey should be understood, connected and acted on.",
    "Cici 会读你的笔记、记住你的偏好、帮你整理与检索，\n并在你同意时创建待办、安排提醒。":
        "Cici reads your notes, remembers your preferences, organizes and retrieves them,\nand — with your approval — creates to-dos and reminders.",
    "本地优先": "Local-first",
    "笔记、索引与记忆不离开你的电脑": "Notes, indexes and memories never leave your computer",
    "Agent 原生": "Agent-native",
    "模型直接调用工具，而不是解析 JSON 文本":
        "Models call tools natively instead of parsing JSON text",
    "越用越懂你": "Gets better as you use it",
    "分层记忆与可审计的经验沉淀": "Layered memory and auditable experience",
    "开始之前": "Before you start",
    "OpenNote 需要一个大模型服务来驱动 Cici。你可以使用云端 API，\n也可以在本地运行 Ollama。配置大约需要 1 分钟。":
        "OpenNote needs an LLM to power Cici. Use a cloud API or run Ollama locally.\nSetup takes about a minute.",
    "配置 AI 服务": "Configure AI",
    "先跳过，稍后配置": "Skip for now",
    "选择模型服务": "Choose a provider",
    "推荐 DeepSeek（中文与工具调用均衡）或 Ollama（完全本地）。":
        "DeepSeek is recommended for balanced Chinese and tool calling, or Ollama for a fully local setup.",
    "本地可留空": "Leave empty for local",
    "跳过": "Skip",
    "API Key 会存储在系统安全存储中。你也可以之后在设置里更换服务商。":
        "The API key is stored in the local encrypted vault. You can change providers later in Settings.",
    "最后几件事": "Last few things",
    "这些选项随时可以在设置里修改。": "You can change these anytime in Settings.",
    "Cici 会记住你的偏好、项目与经验":
        "Cici remembers your preferences, projects and experience",
    "在笔记库中做混合检索，回答时引用来源":
        "Hybrid retrieval across your notes, with citations in answers",
    "识别时间承诺": "Detect time commitments",
    "从笔记中发现会议与待办，先询问再创建":
        "Find meetings and to-dos in notes, and ask before creating them",
    "进入 OpenNote": "Enter OpenNote",
    "识别失败": "Recognition failed",
    "工具安装失败": "Tool installation failed",
    "本地下载 · 本地转录 · AI 结构化整理":
        "Local download · Local transcription · AI structuring",
    "来源": "Source",
    "用户关闭": "Closed by user",
    "从链接导入": "Import from link",
    "支持大多数视频网站与播客。需要登录的内容可先在设置中选择浏览器 Cookie。":
        "Supports most video sites and podcasts. For login-only content, choose browser cookies in Settings first.",
    "粘贴视频 / 播客链接…": "Paste a video or podcast link…",
    "粘贴": "Paste",
    "识别中…": "Recognizing…",
    "识别链接": "Recognize link",
    "或": "or",
    "选择本地音视频文件": "Choose a local audio/video file",
    "自动安装缺失工具": "Auto-install missing tools",
    "加速：": "Acceleration:",
    "转录完全在本地进行": "transcription runs entirely on-device",
    "链接导入": "Link import",
    "转录模型": "Transcription model",
    "在正文中标注时间点，便于回看": "Mark timestamps in the note for easy review",
    "尚未配置 AI 服务，智能优化和平衡将退化为本地段落切分，摘要为本地摘录。":
        "No AI provider configured. Smart optimize and Balanced will fall back to local paragraph splitting, with an extractive summary.",
    "正在准备…": "Preparing…",
    "笔记已生成": "Note created",
    "下载中": "Downloading",
    "发现新版本": "New version available",
    "更新内容": "What's new",
    "下载并安装": "Download and install",
    "打开发布页": "Open release page",
    "打开安装包": "Open installer",
    "发布页": "Release page",
    "重试下载": "Retry download",
    "稍后": "Later",
    "这个版本没有附加说明。": "This release has no notes.",
    "安装包已下载，可以打开安装。": "The installer is downloaded and ready to open.",
    "安装包已下载并交给系统打开。": "The installer is downloaded and handed to the system.",
    "软件更新": "Software update",
    "有新版本": "Update available",
    "已是最新": "Up to date",
    "公告": "Announcement",
    "知道了": "Got it",
    "不再提醒": "Don't remind me again",
    "自动检查更新": "Automatically check for updates",
    "任务到点时发送系统通知，横幅样式可在系统设置中调整":
        "Send a system notification when a task is due; the banner style can be changed in System Settings.",
    "任务到点时发送常驻通知，需手动关闭":
        "Send a persistent notification when a task is due, dismissed manually.",
    "每次启动时从 OpenNote 更新服务检查新版本（GitHub 作为备用更新源），有更新会在窗口边角提示":
        "Check the OpenNote update service for a new release at launch (GitHub is the fallback), with an update prompt in the window corner.",
    "检查更新会先访问 OpenNote 更新服务，不可用时回落到 GitHub；如果当前网络访问不了，可以稍后再试。这不影响笔记、Cici 和本地引擎的正常使用。":
        "Update checks try the OpenNote update service first and fall back to GitHub. If neither is reachable, try again later. Notes, Cici and local engines keep working.",
    "准备模型": "Preparing model",
    "提取音频": "Extracting audio",
    "本地转录": "Local transcription",
    "安装引擎": "Installing engine",
    "处理中": "Processing",
    "提示：首次使用会下载所需模型，可能需要几分钟":
        "First use downloads the required model and may take a few minutes",
    "Base（推荐）": "Base (recommended)",
    "Small（更准）": "Small (more accurate)",
    "Medium（最准）": "Medium (most accurate)",
    "Tiny（最快）": "Tiny (fastest)",
    "Cici 助手": "Cici",
    "Cici 对你和项目的长期理解，可随时查看、修正或忘记":
        "What Cici understands about you and your projects. Review, edit or forget it anytime.",
    "Cici 将忘记你的偏好、项目背景与经验。此操作不可恢复。":
        "Cici will forget your preferences, project context and experience. This cannot be undone.",
    "Whisper 模型": "Whisper model",
    "什么时候应该使用它": "When should it be used?",
    "仅全文检索": "Full-text only",
    "一": "Mon",
    "二": "Tue",
    "三": "Wed",
    "四": "Thu",
    "五": "Fri",
    "六": "Sat",
    "日": "Sun",
    "例如 weekly-review（小写、短横线）": "e.g. weekly-review (lowercase, hyphens)",
    "例如：每天早上 9 点汇总昨天新增的笔记，或每周五生成周报草稿":
        "e.g. Summarize yesterday's new notes every day at 9am, or draft a weekly report every Friday",
    "例如：汇总昨天新增的笔记，列出 3 个值得跟进的事项。":
        "e.g. Summarize yesterday's new notes and list 3 items worth following up.",
    "创建第一个自动化": "Create your first automation",
    "合并、拆分、整理结构、润色、去除口头语/重复/语气词等，会总结要点、提取决议/待办，内容可能发生变化":
        "Merges, splits, restructures, polishes and removes filler/repetition. Adds key points and decisions/to-dos; wording may change.",
    "兼具内容的原汁原味与结构优化，提升可读性":
        "Keeps the original wording while improving structure and readability.",
    "可读性较差，无任何内容改动": "Low readability; content is left completely unchanged.",
    "平衡": "Balanced",
    "智能优化": "Smart optimize",
    "逐字稿": "Verbatim transcript",
    "远程 Embedding": "Remote embeddings",
    "日历/提醒来源": "Calendar/reminder source",
    "打开沉浸式 Agent 模式": "Open immersive Agent mode",
    "技能名只能包含小写字母、数字和短横线":
        "Skill names may only contain lowercase letters, digits and hyphens",
    "步骤、检查清单、输出模板…": "Steps, checklists, output templates…",
    "让 Cici 按计划或事件自动整理、提醒与汇总":
        "Let Cici organize, remind and summarize on a schedule or event",
    "记忆已清空": "Memories cleared",
    "说明与正文不能为空": "Description and body are required",
    "还没有可用的 AI 服务。请展开下方任意提供商完成配置。":
        "No AI provider is available yet. Expand a provider below to configure one.",
    "还没有技能": "No skills yet",
    "还没有自动化": "No automations yet",
    "这个技能解决什么问题": "What does this skill solve?",
    "搜索笔记": "Search notes",
    "读取笔记": "Read note",
    "创建笔记": "Create note",
    "更新笔记": "Update note",
    "追加内容": "Append content",
    "删除笔记": "Delete note",
    "恢复笔记": "Restore note",
    "列出笔记": "List notes",
    "列出分类": "List categories",
    "列出标签": "List tags",
    "检索相关片段": "Search snippets",
    "回忆记忆": "Recall memories",
    "记住信息": "Remember",
    "忘记记忆": "Forget memory",
    "列出记忆": "List memories",
    "读取网页": "Read page",
    "联网搜索": "Web search",
    "获取当前时间": "Current time",
    "读取剪贴板": "Read clipboard",
    "写入剪贴板": "Write clipboard",
    "打开链接": "Open link",
    "发送通知": "Send notification",
    "运行命令": "Run command",
    "浏览文件": "Browse files",
    "读取文件": "Read file",
    "写入文件": "Write file",
    "委派给专家": "Delegate",
    "创建待办/提醒": "Create task/reminder",
    "列出任务": "List tasks",
    "完成任务": "Complete task",
    "调整任务时间": "Reschedule task",
    "删除任务": "Delete task",
    "创建日历事件": "Create calendar event",
    "列出技能": "List skills",
    "查看技能": "View skill",
    "读取技能资源": "Read skill resource",
    "创建技能": "Create skill",
    "运行技能脚本": "Run skill script",
    "通用助手": "General",
    "会议专家": "Meeting specialist",
    "研究专家": "Research specialist",
    "写作教练": "Writing coach",
    "学习教练": "Learning coach",
    "计划专家": "Planning specialist",
    "知识管家": "Knowledge librarian",
    "未配置模型": "No model configured",
    "原生工具调用": "native tool calling",
    "不支持工具": "no tool support",
    "上下文": "context",
    "已重建 \$count 篇笔记的索引": "Rebuilt the index for \$count notes",
    "已重建 \$count 篇索引": "Rebuilt \$count notes",
    "数据目录：": "Data folder:",
    "创建失败：": "Create failed:",
    "连接失败：": "Connection failed:",
    "拉取模型失败：": "Failed to fetch models:",
    "识别失败：": "Recognition failed:",
    "安装失败：": "Installation failed:",
    "工具安装失败：": "Tool installation failed:",
    "插入图片失败：": "Failed to insert image:",
    "加载失败：": "Failed to load:",
    "已完成": "Completed",
    "Agent 依赖模型的原生工具调用能力。若某模型不支持 tools，在复杂任务中可能无法执行笔记操作；可尝试更换模型或服务商。":
        "Agents rely on native tool calling. If a model does not support tools, complex tasks may not be able to modify notes. Try another model or provider.",
    "OpenNote 把笔记、检索、记忆、任务与自动化交给一个可审计的 Agent Harness。模型通过原生工具调用操作本地数据；高风险动作需要你的确认。":
        "OpenNote puts notes, retrieval, memory, tasks and automation behind an auditable Agent Harness. Models operate on local data through native tool calls. High-risk actions need your approval.",
    "OpenNote 需要一个大模型服务来驱动 Cici。你可以使用云端 API，也可以在本地运行 Ollama。配置大约需要 1 分钟。":
        "OpenNote needs an LLM to power Cici. Use a cloud API or run Ollama locally. Setup takes about a minute.",
    "还没有配置 AI 服务。选择一个常见模板，或添加自定义服务商。":
        "No AI provider configured yet. Choose a common preset or add a custom provider.",
    "添加自定义服务商": "Add custom provider",
    "开机自动启动": "Launch at login",
    "登录系统后在后台静默启动，不弹出窗口，让任务提醒和自动化按时运行；关闭后，OpenNote 未运行时这些功能会失效。":
        "Start silently in the background after you log in without opening a window, so reminders and automations can run on time. When this is off, they won't run while OpenNote isn't open.",
    "新建笔记默认格式": "Default format for new notes",
    "点击「新建笔记」或按 ⌘N 时使用。纯文本不会把输入的符号当成格式；":
        "Used when you click “New note” or press ⌘N. Plain text keeps symbols literal;",
    "已有笔记保持原格式。": "existing notes keep their format.",
    "已开启开机自启": "Launch at login enabled",
    "已关闭开机自启": "Launch at login disabled",
    "开机自启设置失败，请检查系统权限或应用所在位置":
        "Couldn't update launch at login. Check system permissions or the app's location.",
    "混合检索（BM25 + 向量）": "Hybrid search (BM25 + vectors)",
    "关闭后只用关键词检索；开启时会先按相关度过滤并重排":
        "Off: keyword search only. On: filter and rerank results by relevance.",
    "最多引用片段数": "Max cited passages",
    "正在启动本地引擎…首次启动可能需要十几秒。":
        "Starting the local engine… the first launch may take a few seconds.",
    "本地引擎运行中 · 嵌入模型未安装，当前使用全文检索。":
        "Local engine running · embedding model not installed; using full-text search.",
    "语义检索已关闭，不会启动本地引擎。":
        "Semantic search is off; the local engine won't start.",
    "本地引擎未运行：将自动降级为全文检索。":
        "Local engine isn't running; falling back to full-text search.",
    "启动引擎": "Start engine",
    "新模型已下载，正在切换并重建向量…":
        "New model downloaded. Switching and rebuilding vectors…",
    "模型已下载，正在重启本地引擎…": "Model downloaded. Restarting the local engine…",
    "模型已安装；启用语义检索后会使用本地向量。":
        "Model installed. Local vectors will be used when semantic search is enabled.",
    "模型已安装，但本地引擎启动失败，请稍后重试。":
        "Model installed, but the local engine failed to start. Try again later.",
    "已切换模型，正在后台重建全部向量索引…":
        "Model switched. Rebuilding all vector indexes in the background…",
    "本地嵌入模型已就绪。": "Local embedding model is ready.",
    "删除本地嵌入模型？": "Delete the local embedding model?",
    "删除后本地向量检索会降级为全文检索；已经生成的向量不会被自动清理。":
        "Local vector search will fall back to full-text search. Existing vectors won't be removed automatically.",
    "已删除本地嵌入模型，检索将使用全文索引。":
        "Local embedding model deleted. Search will use the full-text index.",
    "系统提醒不可用": "System reminders unavailable",
    "已授权系统提醒": "System reminders allowed",
    "系统提醒被拒绝": "System reminders denied",
    "尚未授权系统提醒": "System reminders not authorized",
    "当前平台会把提醒导出为 .ics 文件，或在应用内提示。":
        "This platform exports reminders as .ics files or shows in-app alerts.",
    "带时间的任务会同时写入系统「提醒事项」，到点由系统通知你。":
        "Scheduled tasks are also added to the system Reminders app, and the system notifies you when they're due.",
    "任务仍会保存在应用内。你可以在「系统设置 › 隐私与安全性 › 提醒事项」中重新允许 OpenNote。":
        "Tasks stay in the app. You can allow OpenNote again in System Settings › Privacy & Security › Reminders.",
    "授权后，带时间的任务会同时写入系统「提醒事项」，关闭应用也不会漏掉。":
        "Once allowed, scheduled tasks are also added to the system Reminders app and won't be missed when the app is closed.",
    "授权": "Allow",
    "系统设置": "System Settings",
    "重新检查权限": "Check permissions again",
    "已获得系统提醒权限": "System reminders access granted",
    "未获得权限，可在系统设置中手动允许":
        "Access not granted. You can allow it manually in System Settings.",
    "默认识别语言": "Default transcription language",
    "音视频和录音转笔记默认使用该语言；Whisper 支持 99 种语言。":
        "Used by default for media and recording notes. Whisper supports 99 languages.",
    "（无法确定下载目录）": "(Couldn't determine the Downloads folder)",
    "导出位置": "Export location",
    "下载目录（默认）": "Downloads (default)",
    "自定义": "Custom",
    "导出的 PDF、日历文件会直接写进这个文件夹；保存对话的 zip 时，系统面板也默认打开这里。":
        "Exported PDFs and calendar files are written to this folder. The save dialog for chat zips also opens here.",
    "选择文件夹": "Choose folder",
    "无法打开这个文件夹": "Couldn't open this folder",
    "打开文件夹": "Open folder",
    "已恢复为「下载」目录": "Restored the Downloads folder",
    "恢复默认": "Restore default",
    "选择导出位置": "Choose export location",
    "这个位置无法直接写入，请选择本地文件夹":
        "This location isn't writable. Choose a local folder.",
    "模型通过原生工具调用操作数据；高风险动作需要你的确认。":
        "Models operate on data through native tool calls. High-risk actions need your approval.",
    "跨平台 · 可扩展 · 开源许可 Apache-2.0":
        "Cross-platform · Extensible · Apache-2.0 licensed",
    "友情链接": "Links",
    "官网": "Website",
    "官方文档": "Documentation",
    "下载失败，请重试。": "Download failed. Try again.",
    "未安装。当前使用全文检索；选择版本后下载即可启用本地向量。":
        "Not installed. Full-text search is in use; download a model version to enable local vectors.",
    "重试": "Retry",
    "下载并切换": "Download and switch",
    "下载模型": "Download model",
    "本地嵌入模型": "Local embedding model",
    "模型版本": "Model version",
    "正在重建向量索引…": "Rebuilding the vector index…",
    "已选择": "Selected",
    "检查更新": "Check for updates",
    "已经是最新版本。": "You're on the latest version.",
    "检查更新失败，请稍后重试。": "Couldn't check for updates. Try again later.",
    "安装包已打开，按提示完成安装。":
        "The installer is open. Follow the prompts to finish installing.",
    "查看发布页": "View release page",
    "日志目录尚未初始化": "Log folder isn't initialized yet",
    "无法打开日志文件夹": "Couldn't open the log folder",
    "诊断日志": "Diagnostic logs",
    "跨平台错误记录 · 自动脱敏": "Cross-platform error log · redacted automatically",
    "遇到崩溃、模型下载或转录失败时，导出日志并附在反馈里。":
        "Export logs for feedback if you hit a crash, a model download failure or a transcription failure.",
    "API Key、Token 和带密码的代理地址会自动隐藏。":
        "API keys, tokens and proxy addresses containing passwords are hidden automatically.",
    "打开日志文件夹": "Open log folder",
    "正在导出…": "Exporting…",
    "导出诊断日志": "Export diagnostic logs",
    "未检查": "Not checked",
    "检查中": "Checking",
    "已下载": "Downloaded",
    "失败": "Failed",
    "未知": "Unknown",
    "支持工具": "tool support",
    "例如 deepseek-flash": "e.g. deepseek-flash",
    "上下文上限": "Context limit",
    "留空自动判断，可写 1M / 128k":
        "Leave empty to detect automatically; e.g. 1M / 128k",
    "配置与本地保存的 Key 将被删除；当前使用的服务商不能删除。":
        "Its settings and locally saved key will be deleted. The active provider can't be deleted.",
    "写点什么再保存吧": "Write something before saving.",
    "保存失败": "Save failed",
    "先记下来，稍后再整理。": "Jot it down now; sort it out later.",
    "标题（可选）": "Title (optional)",
    "灵感、片段、待办、突然想到的一句话…":
        "An idea, a snippet, a to-do, anything that just came to mind…",
    "⌘/Ctrl + Enter 保存": "⌘/Ctrl + Enter to save",
    "识别语言": "Transcription language",
    "选择文件或粘贴链接": "Choose a file or paste a link",
    "无法开始转换": "Couldn't start the conversion",
    "视频/音频链接": "Video/audio link",
    "粘贴链接，支持 yt-dlp 可解析的站点": "Paste a link supported by yt-dlp",
    "选择文件": "Choose file",
    "支持常见音视频格式": "Supports common audio and video formats",
    "笔记标题（可选）": "Note title (optional)",
    "正在后台转换…": "Converting in the background…",
    "开始转换": "Start conversion",
    "转换在后台进行，完成后会发送系统通知。":
        "Conversion runs in the background. You'll get a notification when it's done.",
    "音视频笔记": "Media note",
    "未录音": "Not recording",
    "录音失败": "Recording failed",
    "录音已保存，正在调用本地 whisper 转写并生成笔记…":
        "Recording saved. Transcribing locally with Whisper and creating a note…",
    "继续": "Resume",
    "暂停": "Pause",
    "停止并转写": "Stop and transcribe",
    "开始录音": "Start recording",
    "停止后会自动转写为笔记；退出面板不会中断录音。":
        "Stopping automatically transcribes the recording into a note. Closing this panel won't stop the recording.",
    "实时转录仅支持 macOS": "Live transcription is only available on macOS.",
    "未开始": "Not started",
    "本机离线识别 · macOS Speech": "Offline on-device recognition · macOS Speech",
    "macOS Speech · 系统识别": "macOS Speech · system recognition",
    "正在听…": "Listening…",
    "点击开始，把麦克风里的声音实时转成文字。":
        "Click Start to transcribe your microphone in real time.",
    "临时结果只写入临时文件，停止时再统一整理成笔记。":
        "Partial text goes to a temporary file and is turned into a note when you stop.",
    "停止并生成笔记": "Stop and create note",
    "开始实时转录": "Start live transcription",
    "随手记": "Quick capture",
    "录音转笔记": "Recording to note",
    "实时转录": "Live transcription",
    "正在启动麦克风…": "Starting microphone…",
    "录音中": "Recording",
    "已暂停": "Paused",
    "正在保存录音…": "Saving recording…",
    "正在转写…": "Transcribing…",
    "正在启动系统语音识别…": "Starting system speech recognition…",
    "正在实时转录": "Transcribing live",
    "正在结束转录…": "Finishing transcription…",
    "正在整理成笔记…": "Creating note…",
    "实时转录失败": "Live transcription failed",
    "准备开始…": "Getting ready…",
    "正在下载音频…": "Downloading audio…",
    "正在准备音频…": "Preparing audio…",
    "转换失败": "Conversion failed",
    "已有转换任务正在进行，请等它完成":
        "Another conversion is already running. Wait for it to finish.",
    "请选择文件或粘贴链接": "Choose a file or paste a link",
    "打开 OpenNote": "Open OpenNote",
    "退出 OpenNote": "Quit OpenNote",
    "实时转录笔记（macOS）": "Live transcription notes (macOS)",
    "实时转录中": "Transcribing live",
    "无法打开浮动窗口": "Couldn't open the floating window",
    "请稍后重试，或从主界面使用该功能。":
        "Try again later, or use this feature from the main window.",
    "录音已暂停": "Recording paused",
    "Ctrl + Enter 保存": "Ctrl + Enter to save",
    "操作失败": "Operation failed",
    "录音已保存，正在转写并生成笔记…": "Recording saved. Transcribing and creating a note…",
    "导入文档为笔记": "Import documents as notes",
    "导入文档": "Import document",
    "选择要导入的文档": "Choose documents to import",
    "支持 PDF、Word、TXT、Markdown、HTML、PPTX":
        "Supports PDF, Word, TXT, Markdown, HTML, PPTX",
    "PDF / DOCX 会尽量保留标题、段落、列表和表格，原始文件保存在附件里；PDF / PPTX 使用本地解析引擎；扫描版 PDF 没有文字层，需要先做 OCR。旧版 .doc / RTF 依赖系统里已安装的文本转换工具。":
        "PDF / DOCX keep headings, paragraphs, lists and tables where possible, with the original file stored as an attachment. PDF / PPTX use the local parsing engine. Scanned PDFs without a text layer need OCR first. Legacy .doc / RTF files rely on a text conversion tool installed on the system.",
    "可以一次选择多个文件；导入过程不会修改原文件。":
        "You can select multiple files at once. Importing never modifies the originals.",
    "继续导入": "Import more",
    "正在收尾…": "Finishing up…",
    "文档": "document",
    "把可复用的领域工作流交给 Cici；技能包可附带 .py/.sh/.js 脚本，运行脚本需开启本地命令执行":
        "Give Cici reusable domain workflows. Skill packages can include .py/.sh/.js scripts; running scripts requires local command execution.",
    "全部标签": "All tags",
    "脚本由 Agent 在技能目录内执行，每次运行都会请求确认；请先在设置中开启本地命令执行。":
        "Scripts run inside the skill folder via the Agent, with approval for every run. Enable local command execution in Settings first.",
    "标签（可选）": "Tags (optional)",
    "用逗号分隔，例如 周报, 写作, 团队": "Separate with commas, e.g. weekly, writing, team",
    "查找重复": "Find duplicates",
    "查重需要嵌入模型，请先在 设置 → 检索 中启用":
        "Duplicate detection needs an embedding model. Enable it in Settings → Retrieval first.",
    "嵌入模型还没就绪，请等本地引擎启动后再试":
        "The embedding model isn't ready yet. Wait for the local engine to start and try again.",
    "没有发现重复记忆": "No duplicate memories found.",
    "合并失败，请重试": "Merge failed. Try again.",
    "模型暂不可用，已保留去重拼接稿":
        "The model is unavailable, so the de-duplicated draft was kept.",
    "查找重复记忆": "Find duplicate memories",
    "这些记忆说的是同一件事，只是措辞不同。先「重写」把重复表述合成一段，再选一条保留合并，其余会被归档。":
        "These memories say the same thing in different words. Rewrite first to combine them, then choose one to keep when merging; the rest will be archived.",
    "稍后处理": "Later",
    "重写": "Rewrite",
    "合并这组": "Merge group",
    "合并后的内容": "Merged content",
    "检查中…": "Checking…",
    "重新检查": "Check again",
    "检测中…": "Detecting…",
    "CUDA 加速": "CUDA acceleration",
    "驱动过旧 · 需 527.41 以上": "Driver too old · 527.41 or newer required",
    "已下载 · 未启用": "Downloaded · disabled",
    "从文件…": "From file…",
    "移除": "Remove",
    "下载": "Download",
    "从文件导入模型": "Import model from file",
    "支持 ggml 模型文件，需与所选模型档位一致":
        "Supports GGML model files matching the selected tier",
    "时长未知": "Duration unknown",
    "自动化已更新": "Automation updated",
    "自动化执行失败，可在运行记录里查看原因": "Automation failed. Open the run log to see why.",
    "每次执行的时间、耗时与结果；只保留最近 20 次。":
        "When each run happened, how long it took and its result. Only the latest 20 runs are kept.",
    "还没有运行记录": "No runs yet",
    "运行记录": "Run history",
    "运行中": "Running",
    "成功": "Succeeded",
    "执行中": "Running",
    "展开完整日志": "Show full log",
    "编辑自动化": "Edit automation",
    "修改名称、指令、时间与通知方式；运行记录会保留。":
        "Change the name, instruction, schedule and notifications. Run history is kept.",
    "触发方式由原来的设置决定，编辑不会改变它。":
        "The trigger type is kept from the original automation and can't be changed here.",
    "完成后": "When done",
    "静默执行": "Run silently",
    "不弹系统通知，只记录到运行日志": "No system notification; record it in the run log only",
    "显示通知": "Show notification",
    "完成时发一条系统通知": "Send a system notification when it finishes",
    "默认静默；创建后可以在卡片右侧的「编辑」里随时修改。":
        "Silent by default. You can change this anytime from Edit on the card.",
    "更新": "Update",
    "下次运行：未安排": "Next run: not scheduled",
    "完成后不弹系统通知": "No system notification when finished",
    "完成后显示系统通知": "Show a system notification when finished",
    "退出多选": "Exit selection",
    "多选": "Select",
    "取消全选": "Deselect all",
    "全选": "Select all",
    "恢复所选": "Restore selected",
    "永久删除所选": "Permanently delete selected",
    "取消收藏所选": "Unfavorite selected",
    "收藏所选": "Favorite selected",
    "取消置顶所选": "Unpin selected",
    "置顶所选": "Pin selected",
    "移动所选到分类": "Move selected to category",
    "删除所选": "Delete selected",
    "永久删除所选笔记？": "Permanently delete selected notes?",
    "删除所选笔记？": "Delete selected notes?",
    "移入回收站": "Move to trash",
    "移动到分类": "Move to category",
    "所选笔记会统一移动到目标分类。":
        "Selected notes will all be moved to the destination category.",
    "正在运行…": "Running…",
    "待运行": "Waiting",
    "运行日志": "Run log",
    "高精度 FP16": "High precision FP16",
    "均衡 INT8": "Balanced INT8",
    "轻量 Q4": "Lightweight Q4",
    "OpenNote 把笔记、检索、记忆、任务与自动化交给一个可审计的 Agent Harness。模型通过原生工具调用操作数据；高风险动作需要你的确认。":
        "OpenNote puts notes, retrieval, memory, tasks and automation behind an auditable Agent Harness. Models operate on data through native tool calls. High-risk actions need your approval.",
    "没有找到可用的麦克风。请连接麦克风或蓝牙耳机，或在「系统设置 › 声音 › 输入」中选择设备后重试。":
        "No microphone found. Connect a microphone or Bluetooth headset, or choose an input device in System Settings › Sound › Input.",
    "没有麦克风权限。请在「系统设置 › 隐私与安全性 › 麦克风」中允许 OpenNote 后重试。":
        "OpenNote doesn't have microphone access. Allow it in System Settings › Privacy & Security › Microphone, then try again.",
    "麦克风正被其他应用占用。请关闭正在使用麦克风的应用后重试。":
        "Another app is using the microphone. Close it and try again.",
    "当前麦克风不支持可用的录音格式。请换一个输入设备后重试。":
        "This microphone doesn't support an available recording format. Choose another input device and try again.",
    "无法启动录音。请检查麦克风是否已连接，然后在「系统设置 › 声音 › 输入」中选择输入设备后重试。":
        "Couldn't start recording. Make sure the microphone is connected, then choose an input device in System Settings › Sound › Input.",
    "暂停录音失败，请重试。": "Couldn't pause recording. Try again.",
    "继续录音失败。请检查麦克风是否仍然连接，然后重试。":
        "Couldn't resume recording. Check that the microphone is still connected and try again.",
    "录音文件没有生成，请重试。": "The recording file wasn't created. Try again.",
    "保存录音失败，请重试；如果反复失败，请检查磁盘空间。":
        "Couldn't save the recording. Try again; if it keeps failing, check available disk space.",
    "当前系统没有可用的 Speech 服务。": "No Speech service is available on this system.",
    "无法启动系统语音识别": "Couldn't start system speech recognition",
    "系统语音识别中断": "System speech recognition stopped unexpectedly",
    "系统语音识别没有返回文本": "System speech recognition returned no text",
    "没有识别到语音，未生成笔记。": "No speech was recognized, so no note was created.",
    "已有转换任务正在进行": "Another conversion is already running",
    "请稍后重试": "Try again later",
    "用户取消": "Cancelled by user",
    "网络音视频": "Online media",
    "本地文件": "Local file",
    "麦克风录音": "Microphone recording",
    "麦克风 · macOS Speech": "Microphone · macOS Speech",
    "录音（退出时保存）": "Recording (saved on exit)",
    "实时转录（退出时保存）": "Live transcript (saved on exit)",
    "> 退出 OpenNote 时保存的录音文件。可稍后用「音视频转笔记」重新转写。":
        "> Recording saved when you quit OpenNote. You can transcribe it later with Media to note.",
    "正在压缩上下文，完成后再发送":
        "Compacting context. Your message will be sent when it finishes.",
    "压缩会话上下文：保真摘要较早的对话，保留最近的消息":
        "Compact the conversation: summarize earlier messages faithfully and keep recent ones.",
    "当前没有可压缩的内容": "There's nothing to compact yet.",
    "这篇笔记已被删除": "This note was deleted.",
    "导出对话": "Export conversation",
    "导出为 zip": "Export as zip",
    "没有匹配的命令或技能": "No matching commands or skills",
    "命令与技能 · ↑↓ 选择 · Enter 执行 · Esc 关闭":
        "Commands & skills · ↑↓ select · Enter run · Esc close",
    "已复制": "Copied",
    "复制": "Copy",
    "文件": "File",
    "在访达中显示": "Reveal in Finder",
    "已压缩较早的历史对话，摘要已保存":
        "Earlier messages were compacted and the summary was saved.",
    "读取对话": "Reading conversation",
    "未知原因": "Unknown reason",
    "准备中": "Preparing",
    "压缩完成后会自动发送你刚才的消息":
        "Your message will be sent automatically when compaction finishes.",
    "压缩期间发送的消息会排队，完成后自动发出":
        "Messages sent while compacting are queued and sent when it finishes.",
    "命中率按相邻两次请求共享的前缀计算；新会话首轮没有可比对象，显示 —。":
        "Hit rate is based on the shared prefix of two consecutive requests. The first request of a new conversation has nothing to compare, so it shows —.",
    "上限来自模型声明或「设置 → AI 服务 → 上下文上限」，可在那里改。":
        "The limit comes from the model declaration or Settings → AI services → Context limit, where you can change it.",
    "再次点击收起笔记": "Click again to collapse the note",
    "子分类会一并删除。请选择如何处理其中的笔记；":
        "Subcategories will also be deleted. Choose what to do with the notes;",
    "选择删除时笔记会先移入回收站，仍可恢复。":
        "if you choose to delete them, the notes are moved to the trash and can still be restored.",
    "删除后无法恢复分类，笔记本身不受影响。":
        "Deleting the category can't be undone. The notes themselves are unaffected.",
    "保留这些笔记，只删除分类；笔记会变成“未分类”，不会移入回收站。":
        "Keep these notes and delete only the category. The notes become uncategorized and are not moved to the trash.",
    "重命名": "Rename",
    "生成保真摘要": "Generating faithful summary",
    "写入摘要": "Writing summary",
    "点击「新建笔记」或按 ⌘N 时使用。纯文本不会把输入的符号当成格式；已有笔记保持原格式。":
        "Used when you click “New note” or press ⌘N. Plain text keeps symbols literal; existing notes keep their format.",
    "遇到崩溃、模型下载或转录失败时，导出日志并附在反馈里。API Key、Token 和带密码的代理地址会自动隐藏。":
        "Export logs for feedback if you hit a crash, a model download failure or a transcription failure. API keys, tokens and proxy addresses containing passwords are hidden automatically.",
  };

  static final RegExp _runningStatus = RegExp(r'^正在(.+)…$');

  static final List<_Rule> _rules = [
    _Rule(
      RegExp(r'^已压缩 (\d+) 条历史对话（约 (.+) tokens）$'),
      (m) =>
          'Compacted ${m[1]} earlier ${m[1] == '1' ? 'message' : 'messages'} (about ${m[2]} tokens)',
    ),
    _Rule(
      RegExp(r'^(\d+) 字 · 更新于 (.+)$'),
      (m) => '${m[1]} words · updated ${m[2]}',
    ),
    _Rule(
      RegExp(r'^包含 (\d+) 个子分类$'),
      (m) =>
          'includes ${m[1]} ${m[1] == '1' ? 'subcategory' : 'subcategories'}',
    ),
    _Rule(
      RegExp(r'^共 (\d+) 篇笔记$'),
      (m) => '${m[1]} ${m[1] == '1' ? 'note' : 'notes'} total',
    ),
    _Rule(RegExp(r'^压缩失败：(.+)$'), (m) => 'Compaction failed: ${m[1]}'),
    _Rule(RegExp(r'^导出失败：(.+)$'), (m) => 'Export failed: ${m[1]}'),
    _Rule(RegExp(r'^插入图片失败：(.+)$'), (m) => 'Failed to insert image: ${m[1]}'),
    _Rule(RegExp(r'^打不开这个文件：(.+)$'), (m) => "Couldn't open this file: ${m[1]}"),
    _Rule(RegExp(r'^找不到这个文件：(.+)$'), (m) => "Couldn't find this file: ${m[1]}"),
    _Rule(RegExp(r'^点击打开\n(.+)$'), (m) => 'Click to open\n${m[1]}'),
    _Rule(
      RegExp(r'^已更新 (\d+) 条长期记忆$'),
      (m) => 'Updated ${m[1]} long-term ${m[1] == '1' ? 'memory' : 'memories'}',
    ),
    _Rule(
      RegExp(r'^已导出 (\d+) 条消息到 (.+)$'),
      (m) =>
          'Exported ${m[1]} ${m[1] == '1' ? 'message' : 'messages'} to ${m[2]}',
    ),
    _Rule(
      RegExp(r'^(.+)在回收站里，可在列表里恢复$'),
      (m) => '${m[1]} is in the trash. Restore it from the list.',
    ),
    _Rule(
      RegExp(r'^已添加到任务，并导出日历文件$'),
      (_) => 'Added to tasks and exported a calendar file',
    ),
    _Rule(
      RegExp(r'^已添加到任务，并写入系统(日历|提醒)$'),
      (m) =>
          'Added to tasks and saved to system ${m[1] == '日历' ? 'calendar' : 'reminders'}',
    ),
    _Rule(
      RegExp(r'^已添加到任务，但系统(日历|提醒)未写入：(.+)$'),
      (m) =>
          "Added to tasks, but couldn't write to system ${m[1] == '日历' ? 'calendar' : 'reminders'}: ${m[2]}",
    ),
    _Rule(
      RegExp(r'^上下文 (.+) / (.+)（(.+)%，估算）$'),
      (m) => 'Context ${m[1]} / ${m[2]} (${m[3]}%, estimated)',
    ),
    _Rule(RegExp(r'^会话累计 (.+) tokens$'), (m) => 'Session total ${m[1]} tokens'),
    _Rule(RegExp(r'^缓存命中率 (.+)$'), (m) => 'Cache hit rate ${m[1]}'),
    _Rule(
      RegExp(r'^上次请求 (.+) tokens，命中 (.+)$'),
      (m) => 'Last request ${m[1]} tokens · ${m[2]} cached',
    ),
    _Rule(RegExp(r'^上次请求 (.+) tokens$'), (m) => 'Last request ${m[1]} tokens'),
    _Rule(RegExp(r'^模型 (.+)$'), (m) => 'Model ${m[1]}'),
    _Rule(
      RegExp(r'^正在压缩上下文 · (.+) · 已用 (\d+) 秒$'),
      (m) => 'Compacting context · ${_en[m[1]] ?? m[1]} · ${m[2]}s elapsed',
    ),
    _Rule(
      RegExp(r'^正在压缩上下文 · (.+)$'),
      (m) => 'Compacting context · ${_en[m[1]] ?? m[1]}',
    ),
    _Rule(
      RegExp(r'^已压缩 (\d+) 条历史对话$'),
      (m) =>
          'Compacted ${m[1]} earlier ${m[1] == '1' ? 'message' : 'messages'}',
    ),
    _Rule(RegExp(r'^（约 (.+) tokens）$'), (m) => '(about ${m[1]} tokens)'),
    _Rule(RegExp(r'^保存失败：(.+)$'), (m) => 'Save failed: ${m[1]}'),
    _Rule(RegExp(r'^未知操作：(.+)$'), (m) => 'Unknown action: ${m[1]}'),
    _Rule(
      RegExp(r'^无法创建临时转录文件：(.+)$'),
      (m) => "Couldn't create the temporary transcript file: ${m[1]}",
    ),
    _Rule(
      RegExp(r'^结束实时转录失败：(.+)$'),
      (m) => 'Failed to finish live transcription: ${m[1]}',
    ),
    _Rule(
      RegExp(r'^整理实时转录失败：(.+)$'),
      (m) => 'Failed to turn the live transcript into a note: ${m[1]}',
    ),
    _Rule(
      RegExp(r'^《(.+)》已保存到 OpenNote$'),
      (m) => '“${m[1]}” was saved to OpenNote.',
    ),
    _Rule(
      RegExp(r'^录音笔记 (.+)（(WAV|M4A)）$'),
      (m) => 'Recording note ${m[1]} (${m[2]})',
    ),
    _Rule(
      RegExp(r'^实时转录 (\d{4}-\d{2}-\d{2} \d{2}:\d{2})$'),
      (m) => 'Live transcript ${m[1]}',
    ),
    _Rule(RegExp(r'^加载失败：(.+)$'), (m) => 'Failed to load: ${m[1]}'),
    _Rule(RegExp(r'^已选 (\d+) 篇$'), (m) => '${m[1]} selected'),
    _Rule(
      RegExp(r'^已收藏 (\d+) 篇笔记$'),
      (m) => 'Favorited ${m[1]} ${m[1] == '1' ? 'note' : 'notes'}',
    ),
    _Rule(
      RegExp(r'^已取消收藏 (\d+) 篇笔记$'),
      (m) => 'Removed ${m[1]} ${m[1] == '1' ? 'note' : 'notes'} from favorites',
    ),
    _Rule(
      RegExp(r'^已置顶 (\d+) 篇笔记$'),
      (m) => 'Pinned ${m[1]} ${m[1] == '1' ? 'note' : 'notes'}',
    ),
    _Rule(
      RegExp(r'^已取消置顶 (\d+) 篇笔记$'),
      (m) => 'Unpinned ${m[1]} ${m[1] == '1' ? 'note' : 'notes'}',
    ),
    _Rule(
      RegExp(r'^(\d+) 篇笔记将被永久删除，无法恢复。$'),
      (m) =>
          '${m[1]} notes will be permanently deleted. This can\'t be undone.',
    ),
    _Rule(
      RegExp(r'^(\d+) 篇笔记将被移入回收站，可以随时恢复。$'),
      (m) =>
          '${m[1]} notes will be moved to the trash. You can restore them anytime.',
    ),
    _Rule(
      RegExp(r'^已永久删除 (\d+) 篇笔记$'),
      (m) => 'Permanently deleted ${m[1]} ${m[1] == '1' ? 'note' : 'notes'}',
    ),
    _Rule(
      RegExp(r'^已移入回收站 (\d+) 篇笔记$'),
      (m) => 'Moved ${m[1]} ${m[1] == '1' ? 'note' : 'notes'} to trash',
    ),
    _Rule(
      RegExp(r'^已恢复 (\d+) 篇笔记$'),
      (m) => 'Restored ${m[1]} ${m[1] == '1' ? 'note' : 'notes'}',
    ),
    _Rule(
      RegExp(r'^已取消 (\d+) 篇笔记的分类$'),
      (m) =>
          'Removed the category from ${m[1]} ${m[1] == '1' ? 'note' : 'notes'}',
    ),
    _Rule(
      RegExp(r'^已移动 (\d+) 篇笔记$'),
      (m) => 'Moved ${m[1]} ${m[1] == '1' ? 'note' : 'notes'}',
    ),
    _Rule(RegExp(r'^运行记录 · (.+)$'), (m) => 'Run history · ${m[1]}'),
    _Rule(RegExp(r'^事件：(.+)$'), (m) => 'Event: ${m[1]}'),
    _Rule(RegExp(r'^关键词：(.+)$'), (m) => 'Keywords: ${m[1]}'),
    _Rule(
      RegExp(r'^下次运行：(.+?) · 已运行 (\d+) 次 · 上次用时 (\d+(?:\.\d+)?) 秒$'),
      (m) =>
          'Next run: ${m[1] == '未安排' ? 'not scheduled' : m[1]} · ran ${m[2]} times · last took ${m[3]}s',
    ),
    _Rule(
      RegExp(r'^下次运行：(.+?) · 已运行 (\d+) 次 · 上次用时 (\d+) 分 (\d+) 秒$'),
      (m) =>
          'Next run: ${m[1] == '未安排' ? 'not scheduled' : m[1]} · ran ${m[2]} times · last took ${m[3]}m ${m[4]}s',
    ),
    _Rule(
      RegExp(r'^下次运行：(.+?) · 已运行 (\d+) 次$'),
      (m) =>
          'Next run: ${m[1] == '未安排' ? 'not scheduled' : m[1]} · ran ${m[2]} times',
    ),
    _Rule(RegExp(r'^每天 (.+)$'), (m) => 'Daily ${m[1]}'),
    _Rule(
      RegExp(r'^每周 (.+)$'),
      (m) =>
          'Weekly ${m[1]!.replaceAll('MO', 'Mon').replaceAll('TU', 'Tue').replaceAll('WE', 'Wed').replaceAll('TH', 'Thu').replaceAll('FR', 'Fri').replaceAll('SA', 'Sat').replaceAll('SU', 'Sun')}',
    ),
    _Rule(RegExp(r'^用时 (\d+(?:\.\d+)?) 秒$'), (m) => 'Took ${m[1]}s'),
    _Rule(RegExp(r'^用时 (\d+) 分 (\d+) 秒$'), (m) => 'Took ${m[1]}m ${m[2]}s'),
    _Rule(RegExp(r'^(\d+(?:\.\d+)?) 秒$'), (m) => '${m[1]}s'),
    _Rule(RegExp(r'^(\d+) 分 (\d+) 秒$'), (m) => '${m[1]}m ${m[2]}s'),
    _Rule(RegExp(r'^识别失败：(.+)$'), (m) => 'Recognition failed: ${m[1]}'),
    _Rule(RegExp(r'^工具安装失败：(.+)$'), (m) => 'Tool installation failed: ${m[1]}'),
    _Rule(
      RegExp(r'^CUDA 加速包安装失败：(.+)$'),
      (m) => 'CUDA package installation failed: ${m[1]}',
    ),
    _Rule(
      RegExp(r'^CUDA 加速包操作失败：(.+)$'),
      (m) => 'CUDA package operation failed: ${m[1]}',
    ),
    _Rule(
      RegExp(r'^whisper\.cpp 更新失败：(.+)$'),
      (m) => 'whisper.cpp update failed: ${m[1]}',
    ),
    _Rule(RegExp(r'^模型导入失败：(.+)$'), (m) => 'Model import failed: ${m[1]}'),
    _Rule(RegExp(r'^已导入 (.+) 模型$'), (m) => 'Imported ${m[1]} model'),
    _Rule(
      RegExp(r'^内置 whisper\.cpp (.*) 可更新（当前 (.+)）$'),
      (m) => 'Bundled whisper.cpp ${m[1]} update available (current ${m[2]})',
    ),
    _Rule(RegExp(r'^已启用 · (.+)$'), (m) => 'Enabled · ${m[1]}'),
    _Rule(RegExp(r'^未下载 · (.+)$'), (m) => 'Not downloaded · ${m[1]}'),
    _Rule(
      RegExp(r'^(\d+) 字 · (.+)$'),
      (m) => '${m[1]} words · ${_en[m[2]] ?? m[2]}',
    ),
    _Rule(RegExp(r'^安装失败：(.+)$'), (m) => 'Installation failed: ${m[1]}'),
    _Rule(RegExp(r'^创建失败：(.+)$'), (m) => "Couldn't create: ${m[1]}"),
    _Rule(
      RegExp(r'^已合并 (\d+) 条记忆$'),
      (m) => 'Merged ${m[1]} ${m[1] == '1' ? 'memory' : 'memories'}',
    ),
    _Rule(
      RegExp(r'^已合并 (\d+) 组重复记忆$'),
      (m) => 'Merged ${m[1]} duplicate ${m[1] == '1' ? 'group' : 'groups'}',
    ),
    _Rule(
      RegExp(r'^已重写 (\d+) 组，(\d+) 组失败$'),
      (m) => 'Rewrote ${m[1]} groups; ${m[2]} failed',
    ),
    _Rule(RegExp(r'^已重写 (\d+) 组$'), (m) => 'Rewrote ${m[1]} groups'),
    _Rule(RegExp(r'^重写中 (\d+)/(\d+)$'), (m) => 'Rewriting ${m[1]}/${m[2]}'),
    _Rule(RegExp(r'^全部重写（(\d+) 组）$'), (m) => 'Rewrite all (${m[1]} groups)'),
    _Rule(RegExp(r'^全部合并（(\d+) 组）$'), (m) => 'Merge all (${m[1]} groups)'),
    _Rule(
      RegExp(r'^(\d+) 条 · 点击行选择保留项$'),
      (m) =>
          '${m[1]} ${m[1] == '1' ? 'item' : 'items'} · click a row to choose what to keep',
    ),
    _Rule(
      RegExp(r'^正在导入 (\d+)/(\d+)(?: · (.+))?$'),
      (m) => m[3] == null || m[3]!.isEmpty
          ? 'Importing ${m[1]}/${m[2]}'
          : 'Importing ${m[1]}/${m[2]} · ${m[3]}',
    ),
    _Rule(
      RegExp(r'^已导入 (\d+) 篇(?: · (\d+) 篇失败)?$'),
      (m) => m[2] == null || m[2]!.isEmpty
          ? 'Imported ${m[1]} ${m[1] == '1' ? 'note' : 'notes'}'
          : 'Imported ${m[1]} ${m[1] == '1' ? 'note' : 'notes'} · ${m[2]} failed',
    ),
    _Rule(RegExp(r'^正在解析 (.+)$'), (m) => 'Parsing ${m[1]}'),
    _Rule(
      RegExp(r'^无法打开文件选择器：(.+)$'),
      (m) => "Couldn't open the file picker: ${m[1]}",
    ),
    _Rule(
      RegExp(r'^(.+) · 上下文 (.+) · 支持工具$'),
      (m) => '${m[1]} · ${m[2]} context · tool support',
    ),
    _Rule(
      RegExp(r'^已更新模型列表，共 (\d+) 个可用模型$'),
      (m) => 'Model list updated: ${m[1]} models available',
    ),
    _Rule(
      RegExp(r'^模型列表中已经有 (.+)$'),
      (m) => '${m[1]} is already in the model list',
    ),
    _Rule(
      RegExp(r'^模型列表中已经有 (.+)$'),
      (m) => '${m[1]} is already in the model list',
    ),
    _Rule(RegExp(r'^当前按 (.+) 预算$'), (m) => 'Budgeting for ${m[1]}'),
    _Rule(RegExp(r'^删除「(.+)」？$'), (m) => 'Delete “${m[1]}”?'),
    _Rule(RegExp(r'^(.+)\n上下文 (.+)$'), (m) => '${m[1]}\nContext ${m[2]}'),
    _Rule(RegExp(r'^连接失败：(.+)$'), (m) => 'Connection failed: ${m[1]}'),
    _Rule(RegExp(r'^拉取模型失败：(.+)$'), (m) => 'Failed to fetch models: ${m[1]}'),
    _Rule(
      RegExp(r'^(.+) · 上下文 (.+) · (原生工具调用|不支持工具)$'),
      (m) =>
          '${m[1]} · ${m[2]} context · ${m[3] == '原生工具调用' ? 'native tool calling' : 'no tool support'}',
    ),
    _Rule(
      RegExp(r'^(.+) 已在列表中，展开即可修改。$'),
      (m) => '${m[1]} is already in the list. Expand it to edit.',
    ),
    _Rule(
      RegExp(r'^已添加 (.+)，展开填写 API Key。$'),
      (m) => 'Added ${m[1]}. Expand it to enter your API key.',
    ),
    _Rule(RegExp(r'^正在下载 (.+)…$'), (m) => 'Downloading ${m[1]}…'),
    _Rule(
      RegExp(r'^(.+) 已就绪，约 (\d+) MB。$'),
      (m) => '${_en[m[1]] ?? m[1]} is ready (about ${m[2]} MB).',
    ),
    _Rule(
      RegExp(r'^当前生效：(.+)（约 (\d+) MB）。已选择 (.+)（约 (\d+) MB），下载并切换后会重建向量索引。$'),
      (m) =>
          'Active: ${_en[m[1]] ?? m[1]} (about ${m[2]} MB). Selected ${_en[m[3]] ?? m[3]} (about ${m[4]} MB); downloading and switching will rebuild the vector index.',
    ),
    _Rule(
      RegExp(r'^当前生效：(.+)（约 (\d+) MB）。$'),
      (m) => 'Active: ${_en[m[1]] ?? m[1]} (about ${m[2]} MB).',
    ),
    _Rule(
      RegExp(r'^已选择 (.+)（约 (\d+) MB），$'),
      (m) => 'Selected ${_en[m[1]] ?? m[1]} (about ${m[2]} MB),',
    ),
    _Rule(
      RegExp(r'^下载并切换后会重建向量索引。$'),
      (_) => 'Downloading and switching will rebuild the vector index.',
    ),
    _Rule(
      RegExp(r'^导出位置已改为 (.+)$'),
      (m) => 'Export location changed to ${m[1]}',
    ),
    _Rule(RegExp(r'^无法打开 (.+)$'), (m) => "Couldn't open ${m[1]}"),
    _Rule(RegExp(r'^当前版本 (.+)$'), (m) => 'Current version ${m[1]}'),
    _Rule(RegExp(r'^发现 v(.+)$'), (m) => 'v${m[1]} available'),
    _Rule(RegExp(r'^保存位置：(.+)$'), (m) => 'Saved to: ${m[1]}'),
    _Rule(
      RegExp(r'^诊断日志已导出：(.+)$'),
      (m) => 'Diagnostic logs exported: ${m[1]}',
    ),
    _Rule(
      RegExp(r'^导出诊断日志失败：(.+)$'),
      (m) => 'Failed to export diagnostic logs: ${m[1]}',
    ),
    _Rule(RegExp(r'^当前日志：(.+)$'), (m) => 'Current log: ${m[1]}'),
    _Rule(RegExp(r'^正在下载(.*)$'), (m) => 'Downloading${m[1]}'),
    _Rule(
      RegExp(r'^下载中 (\d+)% · (.+) / (.+) MB(.*)$'),
      (m) => 'Downloading ${m[1]}% · ${m[2]} / ${m[3]} MB${m[4]}',
    ),
    _Rule(
      RegExp(r'^累计 (.+) tokens · (\d+) 次运行$'),
      (m) => '${m[1]} tokens · ${m[2]} runs total',
    ),
    _Rule(
      RegExp(r'^只读模式访问你的 (\d+) 篇笔记，\n先引用原文，再陪你把它讲透。$'),
      (m) =>
          'Read-only access to your ${m[1]} notes,\nthen I quote the source and we work through it together.',
    ),
    _Rule(
      RegExp(r'^只读模式访问你的笔记，\n先引用原文，再陪你把它讲透。$'),
      (_) =>
          'Read-only access to your notes,\nthen I quote the source and we work through it together.',
    ),
    _Rule(RegExp(r'^学习材料：(.+)$'), (m) => 'Study material: ${m[1]}'),
    _Rule(RegExp(r'^本次 (\d+) 段$'), (m) => '${m[1]} passages this turn'),
    _Rule(
      RegExp(r'^(\d+) 段 · 含 (\d+) 段弱相关$'),
      (m) => '${m[1]} passages · ${m[2]} weakly related',
    ),
    _Rule(RegExp(r'^(\d+) 段$'), (m) => '${m[1]} passages'),
    _Rule(
      RegExp(r'^知识库 (\d+) 篇 · 本地只读$'),
      (m) => 'Knowledge base: ${m[1]} notes · local read-only',
    ),
    _Rule(
      RegExp(r'^(\d+) 字符 · 点击打开$'),
      (m) => '${m[1]} characters · click to open',
    ),
    _Rule(RegExp(r'^(\d+) 字符 · (.+)$'), (m) => '${m[1]} characters · ${m[2]}'),
    _Rule(
      RegExp(r'^《(.+)》引用了 (\d+) 处$'),
      (m) => '“${m[1]}” is cited ${m[2]} times',
    ),
    _Rule(
      RegExp(r'^引用核对 · (\d+) 处，均为弱相关$'),
      (m) => 'Citation check · ${m[1]} passages, all weakly related',
    ),
    _Rule(
      RegExp(r'^引用核对 · (\d+)/(\d+) 段有来源$'),
      (m) => 'Citation check · ${m[1]}/${m[2]} paragraphs sourced',
    ),
    _Rule(
      RegExp(r'^引用核对 · (\d+) 处来源可追溯$'),
      (m) => 'Citation check · ${m[1]} passages traced',
    ),
    _Rule(
      RegExp(r'^引用核对 · 已移除 (\d+) 处无效编号$'),
      (m) => 'Citation check · removed ${m[1]} invalid markers',
    ),
    _Rule(
      RegExp(
        r'^严格模式要求每个事实段落至少一个非弱相关的 \[S#\]；这段回答有 (\d+) 个事实段落没有标来源。答案保留，建议按段核对。$',
      ),
      (m) =>
          'Strict mode requires a non-weak [S#] for every factual paragraph; ${m[1]} factual paragraphs in this answer have no source. The answer is kept; check it paragraph by paragraph.',
    ),
    _Rule(RegExp(r'^(\d+) 篇笔记$'), (m) => '${m[1]} notes'),
    _Rule(RegExp(r'^(\d+) 个技能$'), (m) => '${m[1]} skills'),
    _Rule(RegExp(r'^(\d+) 个工具$'), (m) => '${m[1]} tools'),
    _Rule(RegExp(r'^(\d+) 个资源$'), (m) => '${m[1]} resources'),
    _Rule(RegExp(r'^(\d+) 个 MCP 服务$'), (m) => '${m[1]} MCP servers'),
    _Rule(RegExp(r'^(\d+) 个提供商$'), (m) => '${m[1]} providers'),
    _Rule(RegExp(r'^(\d+) 条活跃记忆$'), (m) => '${m[1]} active memories'),
    _Rule(RegExp(r'^(\d+) 字符$'), (m) => '${m[1]} characters'),
    _Rule(RegExp(r'^(\d+) 轮$'), (m) => '${m[1]} turns'),
    _Rule(RegExp(r'^(\d+) 分钟$'), (m) => '${m[1]} min'),
    _Rule(RegExp(r'^(\d+) 条$'), (m) => '${m[1]} items'),
    _Rule(RegExp(r'^(\d+) 次$'), (m) => '${m[1]} runs'),
    _Rule(RegExp(r'^已运行 (\d+) 次$'), (m) => 'Ran ${m[1]} times'),
    _Rule(
      RegExp(r'^(\d+) 字 · 更新于 (.+)$'),
      (m) => '${m[1]} words · updated ${m[2]}',
    ),
    _Rule(
      RegExp(r'^已索引 (\d+) 篇 · (\d+) 个片段 · (\d+) 个向量$'),
      (m) => 'Indexed ${m[1]} notes · ${m[2]} chunks · ${m[3]} vectors',
    ),
    _Rule(RegExp(r'^(\d+) 篇笔记的索引$'), (m) => '${m[1]} notes indexed'),
    _Rule(RegExp(r'^(\d+) 篇索引$'), (m) => '${m[1]} notes indexed'),
    _Rule(RegExp(r'^当前使用：(.+)$'), (m) => 'Active: ${m[1]}'),
    _Rule(RegExp(r'^让 Cici 处理「(.+)」$'), (m) => 'Ask Cici to handle “${m[1]}”'),
    _Rule(RegExp(r'^已安装 (.+)$'), (m) => 'Installed ${m[1]}'),
    _Rule(RegExp(r'^已安装技能 (.+)$'), (m) => 'Installed skill ${m[1]}'),
    _Rule(RegExp(r'^已添加 (.+)$'), (m) => 'Added ${m[1]}'),
    _Rule(RegExp(r'^已保存 (.+)$'), (m) => 'Saved ${m[1]}'),
    _Rule(RegExp(r'^参考《(.+)》$'), (m) => 'Reference: “${m[1]}”'),
    _Rule(RegExp(r'^正在参考：(.+)$'), (m) => 'Referencing: ${m[1]}'),
    _Rule(RegExp(r'^链接：(.+)$'), (m) => 'Link: ${m[1]}'),
    _Rule(RegExp(r'^(.+) 副本$'), (m) => '${m[1]} copy'),
    _Rule(
      RegExp(r'^(.+) 分钟前$'),
      (m) => '${m[1]} ${m[1] == '1' ? 'minute' : 'minutes'} ago',
    ),
    _Rule(
      RegExp(r'^(.+) 小时前$'),
      (m) => '${m[1]} ${m[1] == '1' ? 'hour' : 'hours'} ago',
    ),
    _Rule(
      RegExp(r'^(.+) 天前$'),
      (m) => '${m[1]} ${m[1] == '1' ? 'day' : 'days'} ago',
    ),
    _Rule(RegExp(r'^今天 (\d+) 项$'), (m) => '${m[1]} due today'),
    _Rule(RegExp(r'^今天 (.+)$'), (m) => 'Today ${m[1]}'),
    _Rule(RegExp(r'^语义 (\d+)$'), (m) => 'Semantic ${m[1]}'),
    _Rule(RegExp(r'^情景 (\d+)$'), (m) => 'Episodic ${m[1]}'),
    _Rule(RegExp(r'^经验 (\d+)$'), (m) => 'Procedural ${m[1]}'),
    _Rule(
      RegExp(r'^(\d+) 篇 · (\d+) 个片段 · (\d+) 个向量$'),
      (m) => '${m[1]} notes · ${m[2]} chunks · ${m[3]} vectors',
    ),
    _Rule(RegExp(r'^昨天 (.+)$'), (m) => 'Yesterday ${m[1]}'),
    _Rule(RegExp(r'^(\d+) 技能$'), (m) => '${m[1]} skills'),
    _Rule(RegExp(r'^(\d+) 工具$'), (m) => '${m[1]} tools'),
    _Rule(RegExp(r'^v(.+) · (\d+) 资源$'), (m) => 'v${m[1]} · ${m[2]} resources'),
    _Rule(
      RegExp(r'^《(.+)》将被移入回收站，可以随时恢复。$'),
      (m) =>
          '“${m[1]}” will be moved to the trash. You can restore it anytime.',
    ),
    _Rule(RegExp(r'^「(.+)」将被删除。$'), (m) => '“${m[1]}” will be deleted.'),
    _Rule(
      RegExp(r'^「(.+)」及其运行记录将被删除。$'),
      (m) => '“${m[1]}” and its run history will be deleted.',
    ),
    _Rule(
      RegExp(r'^(.+) · 上下文 (\d+)k · 原生工具调用$'),
      (m) => '${m[1]} · ${m[2]}k context · native tool calling',
    ),
    _Rule(
      RegExp(r'^(.+) · 上下文 (\d+)k · 不支持工具$'),
      (m) => '${m[1]} · ${m[2]}k context · no tool support',
    ),
    _Rule(RegExp(r'^上下文 (\d+)k · $'), (m) => '${m[1]}k context · '),
    _Rule(
      RegExp(r'^已重建 (\d+) 篇笔记的索引$'),
      (m) => 'Rebuilt the index for ${m[1]} notes',
    ),
    _Rule(RegExp(r'^已重建 (\d+) 篇索引$'), (m) => 'Rebuilt ${m[1]} notes'),
    _Rule(RegExp(r'^在「(.+)」下新建分类$'), (m) => 'New category under “${m[1]}”'),
    _Rule(RegExp(r'^共 (\d+) 个分类$'), (m) => '${m[1]} categories'),
    _Rule(RegExp(r'^分类 · (\d+) 篇笔记$'), (m) => 'Category · ${m[1]} notes'),
    _Rule(RegExp(r'^(\d+) 篇$'), (m) => '${m[1]} notes'),
    _Rule(
      RegExp(r'^已删除分类，(\d+) 篇笔记已移入回收站$'),
      (m) => 'Category deleted; ${m[1]} notes moved to trash',
    ),
    _Rule(
      RegExp(r'^已删除分类，(\d+) 篇笔记已释放分类$'),
      (m) => 'Category deleted; ${m[1]} notes are now uncategorized',
    ),
    _Rule(RegExp(r'^累计 (.+) 次运行$'), (m) => '${m[1]} runs total'),
    _Rule(RegExp(r'^重要 (\d+)%$'), (m) => 'Importance ${m[1]}%'),
    _Rule(RegExp(r'^置信 (\d+)%$'), (m) => 'Confidence ${m[1]}%'),
    _Rule(
      RegExp(r'^Cici 想记住 (\d+) 条信息$'),
      (m) => 'Cici wants to remember ${m[1]} items',
    ),
    _Rule(
      RegExp(r'^Cici 想要执行「(.+)」：(.+)$'),
      (m) => 'Cici wants to run “${m[1]}”: ${m[2]}',
    ),
    _Rule(RegExp(r'^发现一个(.+)$'), (m) => 'Found a ${m[1]}'),
    _Rule(RegExp(r'^数据目录：(.+)$'), (m) => 'Data folder: ${m[1]}'),
    _Rule(
      RegExp(r'^加速：(.+) · 转录完全在本地进行$'),
      (m) => 'Acceleration: ${m[1]} · transcription runs on-device',
    ),
    _Rule(RegExp(r'^图片无法加载：(.+)$'), (m) => 'Image failed to load: ${m[1]}'),
    _Rule(RegExp(r'^([^：]+)失败：(.+)$'), (m) => '${m[1]} failed: ${m[2]}'),
    _Rule(
      RegExp(r'^下次运行：(.+) · 已运行 (\d+) 次$'),
      (m) => 'Next run: ${m[1]} · ran ${m[2]} times',
    ),
    _Rule(RegExp(r'^下次运行：(.+)$'), (m) => 'Next run: ${m[1]}'),
  ];
}

class _Rule {
  const _Rule(this.pattern, this.build);
  final RegExp pattern;
  final String Function(Match) build;
}

extension AppLocalizationContext on BuildContext {
  bool get isEnglish => AppLocalizations.isEnglish(this);

  String tr(String source) => AppLocalizations.translate(this, source);
}
