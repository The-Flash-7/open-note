// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Text;
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../app/app_state.dart';
import '../../app/update_controller.dart';
import '../../core/app_info.dart';
import '../../core/diagnostics.dart';
import '../../core/export_location.dart';
import '../../core/logger.dart';
import '../../core/platform_info.dart';
import '../../domain/ai_provider.dart';
import '../../domain/media_format_mode.dart';
import '../../domain/app_release.dart';
import '../../domain/app_settings.dart';
import '../../domain/note.dart';
import '../../domain/transcription_language.dart';
import '../../services/local_embedding_model.dart';
import '../../agent/rag/indexer.dart';
import '../../services/system_bridge.dart';
import '../common/formats.dart';
import '../components/app_dialog.dart';
import '../components/app_toast.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';
import 'provider_card.dart';

enum _SettingsSection {
  ai,
  general,
  memory,
  retrieval,
  agent,
  integrations,
  media,
  data,
  about,
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.appState});
  final AppState appState;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const _githubUrl = 'https://github.com/The-Flash-7/open-note';
  static const _websiteUrl = 'https://opennote.zsdn.net/';
  static const _docsUrl = 'https://docs.opennote.zsdn.net/';

  _SettingsSection _section = _SettingsSection.ai;
  TextEditingController? _instructions;
  Timer? _engineTimer;
  SystemPermissions? _permissions;

  bool _devSectionApplied = false;
  bool _permissionsLoaded = false;
  final Set<String> _expandedProviderIds = {};
  LocalEmbeddingModel? _embeddingModel;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_devSectionApplied && kDebugMode) {
      _devSectionApplied = true;
      final dev = Platform.environment['OPENNOTE_DEV_SETTINGS'];
      if (dev != null) {
        _section = switch (dev) {
          'general' => _SettingsSection.general,
          'memory' => _SettingsSection.memory,
          'retrieval' => _SettingsSection.retrieval,
          'agent' => _SettingsSection.agent,
          'integrations' => _SettingsSection.integrations,
          'media' => _SettingsSection.media,
          'data' => _SettingsSection.data,
          'about' => _SettingsSection.about,
          _ => _SettingsSection.ai,
        };
      }
    }
    _embeddingModel = AppScope.servicesOf(context).embeddingModel;
    _instructions ??= TextEditingController(
      text:
          AppScope.servicesOf(context).settings.settings.customInstructions ??
          '',
    );
    if (!_permissionsLoaded) {
      _permissionsLoaded = true;
      _loadPermissions();
    }
    _engineTimer ??= Timer.periodic(const Duration(seconds: 3), (_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _loadPermissions() async {
    final permissions = await AppScope.servicesOf(context).system.permissions();
    if (!mounted) return;
    setState(() => _permissions = permissions);
  }

  @override
  void dispose() {
    // Leaving settings with a pending model choice would otherwise keep the
    // non-active version highlighted the next time the page opens.
    _embeddingModel?.resetSelectionIfNotInstalled();
    _instructions?.dispose();
    _engineTimer?.cancel();
    super.dispose();
  }

  void _selectSection(_SettingsSection section) {
    if (section == _section) return;
    if (_section == _SettingsSection.retrieval) {
      AppScope.servicesOf(
        context,
      ).embeddingModel.resetSelectionIfNotInstalled();
    }
    setState(() => _section = section);
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.servicesOf(context).settings;
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final settings = store.settings;
        return ColoredBox(
          color: context.palette.canvas,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildNav(context),
              Expanded(
                child: ListView(
                  // Symmetric horizontal padding: the old 32/40 pair made the
                  // right gap visibly wider than the left one once the Cici
                  // dock narrowed the settings pane.
                  padding: const EdgeInsets.fromLTRB(32, 28, 32, 60),
                  children: [
                    Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 880),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [_buildSection(context, settings)],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildNav(BuildContext context) {
    final palette = context.palette;
    final updates = AppScope.servicesOf(context).updates;
    return Container(
      width: 210,
      decoration: BoxDecoration(
        color: palette.sidebar,
        border: Border(right: BorderSide(color: palette.border)),
      ),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 20, 12, 20),
        children: [
          Text(
            '设置',
            style: Theme.of(
              context,
            ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 14),
          for (final section in _SettingsSection.values)
            if (section == _SettingsSection.about)
              AnimatedBuilder(
                animation: updates,
                builder: (context, _) => _SettingsNavItem(
                  section: section,
                  selected: _section == section,
                  showDot: updates.hasPendingUpdate,
                  onTap: () => _selectSection(section),
                ),
              )
            else
              _SettingsNavItem(
                section: section,
                selected: _section == section,
                onTap: () => _selectSection(section),
              ),
        ],
      ),
    );
  }

  Widget _buildSection(BuildContext context, AppSettings settings) {
    return switch (_section) {
      _SettingsSection.ai => _aiSection(context, settings),
      _SettingsSection.general => _generalSection(context, settings),
      _SettingsSection.memory => _memorySection(context, settings),
      _SettingsSection.retrieval => _retrievalSection(context, settings),
      _SettingsSection.agent => _agentSection(context, settings),
      _SettingsSection.integrations => _integrationSection(context, settings),
      _SettingsSection.media => _mediaSection(context, settings),
      _SettingsSection.data => _dataSection(context, settings),
      _SettingsSection.about => _aboutSection(context),
    };
  }

  Widget _aiSection(BuildContext context, AppSettings settings) {
    final services = AppScope.servicesOf(context);
    final active = settings.activeProvider;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _heading(
          context,
          'AI 服务',
          '模型是所有 Agent 能力的基础。API Key 使用本地 AES-GCM 加密保险库保存，不会写入笔记或日志。',
        ),
        const SizedBox(height: 16),
        if (active != null)
          _SettingsCard(
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: context.palette.brandSoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.auto_awesome_rounded,
                    size: 20,
                    color: context.palette.brandStrong,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '当前使用：${active.name}',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(
                        '${active.defaultModel} · 上下文 ${ModelContextWindows.label(active.effectiveContextWindow)} · '
                        '${active.supportsTools ? '原生工具调用' : '不支持工具'}',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: context.palette.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (active.apiKey.isEmpty &&
                    active.protocol != AiProtocol.ollama)
                  Text(
                    '未配置 Key',
                    style: TextStyle(
                      color: context.palette.danger,
                      fontSize: 11,
                    ),
                  ),
              ],
            ),
          )
        else
          _SettingsCard(
            child: Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  color: context.palette.warning,
                  size: 18,
                ),
                const SizedBox(width: 8),
                const Expanded(child: Text('还没有配置 AI 服务。选择一个常见模板，或添加自定义服务商。')),
              ],
            ),
          ),
        const SizedBox(height: 16),
        for (final provider in settings.providers) ...[
          ProviderCard(
            key: ValueKey(provider.id),
            provider: provider,
            active: provider.id == settings.activeProviderId,
            expanded: _expandedProviderIds.contains(provider.id),
            onExpansionChanged: (expanded) => setState(() {
              if (expanded) {
                _expandedProviderIds.add(provider.id);
              } else {
                _expandedProviderIds.remove(provider.id);
              }
            }),
            onSetActive: () async {
              await services.settings.setActiveProvider(provider.id);
            },
            onSaved: (value) async {
              await services.settings.upsertProvider(value);
            },
            onRemoved: () async {
              await services.settings.removeProvider(provider.id);
            },
          ),
          const SizedBox(height: 10),
        ],
        const SizedBox(height: 12),
        _SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in [
                    AiProviderPresets.deepSeek(),
                    AiProviderPresets.openAi(),
                    AiProviderPresets.anthropic(),
                    AiProviderPresets.ollama(),
                  ])
                    OutlinedButton(
                      onPressed: () => _addPreset(preset),
                      child: Text(preset.name),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _addProvider,
          icon: const Icon(Icons.add_rounded, size: 17),
          label: const Text('添加自定义服务商'),
        ),
        const SizedBox(height: 20),
        _SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('能力检查', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 6),
              Text(
                'Agent 依赖模型的原生工具调用能力。若某模型不支持 tools，'
                '在复杂任务中可能无法执行笔记操作；可尝试更换模型或服务商。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.palette.textSecondary,
                  height: 1.6,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _generalSection(BuildContext context, AppSettings settings) {
    final store = AppScope.servicesOf(context).settings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _heading(context, '通用', '外观、语言与阅读体验。'),
        const SizedBox(height: 16),
        _SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _label(context, '主题'),
              _ChoiceRow(
                value: settings.themeMode,
                options: const {'system': '跟随系统', 'light': '浅色', 'dark': '深色'},
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(themeMode: value)),
              ),
              const SizedBox(height: 16),
              _label(context, '界面语言'),
              _ChoiceRow(
                value: settings.locale,
                options: const {'zh': '简体中文', 'en': 'English'},
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(locale: value)),
              ),
              const SizedBox(height: 16),
              _SliderRow(
                label: '字号缩放',
                value: settings.fontScale,
                min: 0.85,
                max: 1.25,
                divisions: 8,
                labelText: '${(settings.fontScale * 100).round()}%',
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(fontScale: value)),
              ),
              const SizedBox(height: 8),
              _SwitchRow(
                title: '减少动效',
                description: '降低界面过渡与流式动画的幅度',
                value: settings.reduceMotion,
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(reduceMotion: value)),
              ),
              _SwitchRow(
                title: '显示思考过程',
                description: '在助手回复中展示模型的推理摘要（若服务商提供）',
                value: settings.showThinking,
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(showThinking: value)),
              ),
              if (PlatformInfo.detect().isDesktop) ...[
                const SizedBox(height: 8),
                _SwitchRow(
                  title: '开机自动启动',
                  description:
                      '登录系统后在后台静默启动，不弹出窗口，让任务提醒和自动化按时运行；关闭后，OpenNote 未运行时这些功能会失效。',
                  value: settings.autoStart,
                  onChanged: (value) => _setAutoStart(context, value),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        _SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _label(context, '新建笔记默认格式'),
              _ChoiceRow(
                value: settings.defaultNoteFormat.name,
                options: const {
                  'plainText': '纯文本',
                  'markdown': 'Markdown',
                  'code': '代码',
                },
                onChanged: (value) => store.patch(
                  (s) => s.copyWith(
                    defaultNoteFormat: NoteFormat.values.firstWhere(
                      (format) => format.name == value,
                      orElse: () => NoteFormat.plainText,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '点击「新建笔记」或按 ⌘N 时使用。纯文本不会把输入的符号当成格式；'
                '已有笔记保持原格式。',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: context.palette.textTertiary,
                  height: 1.55,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _setAutoStart(BuildContext context, bool value) async {
    final services = AppScope.servicesOf(context);
    final store = services.settings;
    await store.patch((s) => s.copyWith(autoStart: value));
    final ok = await services.autoStart.apply(value);
    if (!context.mounted) return;
    if (ok) {
      AppToast.show(
        context,
        value ? '已开启开机自启' : '已关闭开机自启',
        type: AppToastType.success,
      );
      return;
    }
    // The switch must not claim a state the OS didn't accept.
    await store.patch((s) => s.copyWith(autoStart: !value));
    if (context.mounted) {
      AppToast.show(
        context,
        '开机自启设置失败，请检查系统权限或应用所在位置',
        type: AppToastType.warning,
      );
    }
  }

  Widget _memorySection(BuildContext context, AppSettings settings) {
    final store = AppScope.servicesOf(context).settings;
    final services = AppScope.servicesOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _heading(context, '记忆', '分层记忆让 Cici 逐渐了解你的偏好、项目与经验。'),
        const SizedBox(height: 16),
        _SettingsCard(
          child: Column(
            children: [
              _SwitchRow(
                title: '启用长期记忆',
                description: '从对话中提取稳定偏好与事实，并在相关任务中召回',
                value: settings.memoryEnabled,
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(memoryEnabled: value)),
              ),
              const SizedBox(height: 8),
              _label(context, '写入方式'),
              _ChoiceRow(
                value: settings.memoryWriteMode,
                options: const {
                  'auto': '自动整理',
                  'confirm': '写入前确认',
                  'off': '不写入',
                },
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(memoryWriteMode: value)),
              ),
              const SizedBox(height: 16),
              _SliderRow(
                label: '每轮最多召回',
                value: settings.memoryRecallLimit.toDouble(),
                min: 3,
                max: 20,
                divisions: 17,
                labelText: context.tr('${settings.memoryRecallLimit} 条'),
                onChanged: (value) => store.patch(
                  (s) => s.copyWith(memoryRecallLimit: value.round()),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () =>
                        widget.appState.setSection(AppSection.memory),
                    icon: const Icon(Icons.psychology_alt_outlined, size: 16),
                    label: const Text('打开记忆中心'),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () async {
                      if (await showConfirmDialog(
                        context,
                        title: '清空所有记忆？',
                        message: 'Cici 将忘记你的偏好、项目背景与经验。此操作不可恢复。',
                        confirmLabel: '清空',
                        destructive: true,
                      )) {
                        await services.memories.clear();
                        if (context.mounted) {
                          AppToast.show(
                            context,
                            '记忆已清空',
                            type: AppToastType.success,
                          );
                        }
                      }
                    },
                    style: TextButton.styleFrom(
                      foregroundColor: context.palette.danger,
                    ),
                    child: const Text('清空记忆'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _retrievalSection(BuildContext context, AppSettings settings) {
    final store = AppScope.servicesOf(context).settings;
    final services = AppScope.servicesOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _heading(context, '检索与知识库', '混合检索负责回答「我的笔记里有没有…」这类问题。'),
        const SizedBox(height: 16),
        _SettingsCard(
          child: Column(
            children: [
              _SwitchRow(
                title: '启用语义检索',
                description: '本地嵌入优先；不可用时自动降级为全文检索',
                value: settings.ragEnabled,
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(ragEnabled: value)),
              ),
              const SizedBox(height: 8),
              _label(context, '嵌入来源'),
              _ChoiceRow(
                value: settings.embeddingMode,
                options: const {
                  'local': '本地引擎',
                  'remote': '远程 Embedding',
                  'off': '仅全文检索',
                },
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(embeddingMode: value)),
              ),
              const SizedBox(height: 8),
              _SwitchRow(
                title: '混合检索（BM25 + 向量）',
                description: '关闭后只用关键词检索；开启时会先按相关度过滤并重排',
                value: settings.hybridSearch,
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(hybridSearch: value)),
              ),
              const SizedBox(height: 8),
              _SliderRow(
                label: '最多引用片段数',
                value: settings.ragTopK.toDouble(),
                min: 3,
                max: 20,
                divisions: 17,
                labelText: context.tr('${settings.ragTopK} 条'),
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(ragTopK: value.round())),
              ),
              const SizedBox(height: 10),
              ListenableBuilder(
                listenable: Listenable.merge([
                  services.python,
                  services.embeddingModel,
                ]),
                builder: (context, _) {
                  final python = services.python;
                  final running = python.isRunning;
                  final starting = python.isStarting;
                  final disabled = !settings.ragEnabled;
                  final modelReady = services.embeddingModel.hasAnyInstalled;
                  final (icon, color, message) = starting
                      ? (
                          Icons.autorenew_rounded,
                          context.palette.textSecondary,
                          '正在启动本地引擎…首次启动可能需要十几秒。',
                        )
                      : running
                      ? (
                          modelReady
                              ? Icons.check_circle_rounded
                              : Icons.info_outline_rounded,
                          modelReady
                              ? context.palette.success
                              : context.palette.warning,
                          modelReady
                              ? '本地引擎运行中 · 向量检索可用'
                              : '本地引擎运行中 · 嵌入模型未安装，当前使用全文检索。',
                        )
                      : disabled
                      ? (
                          Icons.pause_circle_outline_rounded,
                          context.palette.textTertiary,
                          '语义检索已关闭，不会启动本地引擎。',
                        )
                      : (
                          Icons.warning_amber_rounded,
                          context.palette.warning,
                          '本地引擎未运行：将自动降级为全文检索。',
                        );
                  return Row(
                    children: [
                      starting
                          ? SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.6,
                                color: color,
                              ),
                            )
                          : Icon(icon, size: 14, color: color),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          message,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: context.palette.textTertiary),
                        ),
                      ),
                      if (!running && !starting && !disabled)
                        TextButton(
                          onPressed: () async {
                            await python.ensureStarted(
                              supportDirectory: services.database.rootDirectory,
                              settings: settings,
                            );
                            if (python.isRunning &&
                                services.embeddingModel.installed) {
                              await services.indexer.embedMissing();
                            }
                            // The gateway notifies the builder itself; this
                            // setState only refreshes the index stats below.
                            if (mounted) setState(() {});
                          },
                          child: const Text('启动引擎'),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 8),
              FutureBuilder<Map<String, int>>(
                future: services.indexer.stats(),
                builder: (context, snapshot) {
                  final stats = snapshot.data ?? const {};
                  return Row(
                    children: [
                      // The stats line is long and the settings card gets
                      // narrow when the Cici dock is open. Let it wrap instead
                      // of overflowing the card next to the button.
                      Expanded(
                        child: Text(
                          '已索引 ${stats['notes'] ?? 0} 篇 · '
                          '${stats['total'] ?? 0} 个片段 · '
                          '${stats['embedded'] ?? 0} 个向量',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: context.palette.textTertiary),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () async {
                          AppToast.show(context, '正在重建索引…');
                          final count = await services.indexer.indexAll(
                            force: true,
                          );
                          if (context.mounted) {
                            AppToast.show(
                              context,
                              '已重建 $count 篇笔记的索引',
                              type: AppToastType.success,
                            );
                          }
                        },
                        child: const Text('重建索引'),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _LocalEmbeddingModelCard(
          model: services.embeddingModel,
          rebuildProgress: services.indexer.embeddingProgress,
          onDownload: () => _downloadEmbeddingModel(services),
          onCancel: services.embeddingModel.cancel,
          onDelete: () => _deleteEmbeddingModel(services),
        ),
      ],
    );
  }

  Future<void> _downloadEmbeddingModel(AppServices services) async {
    final model = services.embeddingModel;
    final previous = model.installedVariant;
    final selected = model.selectedVariant;
    final switching = previous != null && previous.id != selected.id;
    final downloaded = await model.download();
    if (!downloaded) {
      final message = model.error;
      if (mounted && message != null) {
        AppToast.show(context, message, type: AppToastType.warning);
      }
      return;
    }
    if (mounted) {
      AppToast.show(
        context,
        switching ? '新模型已下载，正在切换并重建向量…' : '模型已下载，正在重启本地引擎…',
      );
    }
    // Stop before deleting the old variant: Windows keeps the loaded ONNX file
    // locked, and the selected variant must be the only one left on disk before
    // the engine starts so it loads the right precision.
    await services.python.stop();
    if (switching) {
      await model.removeOtherVariants(keep: selected);
    }
    if (!services.settings.settings.ragEnabled) {
      if (mounted) {
        AppToast.show(
          context,
          '模型已安装；启用语义检索后会使用本地向量。',
          type: AppToastType.success,
        );
        setState(() {});
      }
      return;
    }
    final started = await services.python.ensureStarted(
      supportDirectory: services.database.rootDirectory,
      settings: services.settings.settings,
    );
    if (switching) {
      // Rebuild even if the engine failed to start: clearing the old-precision
      // vectors now means the next successful start will re-embed them instead
      // of comparing vectors from two different models.
      unawaited(services.indexer.rebuildAllEmbeddings());
    } else if (started) {
      unawaited(services.indexer.embedMissing());
    }
    if (!mounted) return;
    if (!started) {
      AppToast.show(
        context,
        '模型已安装，但本地引擎启动失败，请稍后重试。',
        type: AppToastType.warning,
      );
      return;
    }
    AppToast.show(
      context,
      switching ? '已切换模型，正在后台重建全部向量索引…' : '本地嵌入模型已就绪。',
      type: AppToastType.success,
    );
    setState(() {});
  }

  Future<void> _deleteEmbeddingModel(AppServices services) async {
    final confirmed = await showConfirmDialog(
      context,
      title: '删除本地嵌入模型？',
      message: '删除后本地向量检索会降级为全文检索；已经生成的向量不会被自动清理。',
      confirmLabel: '删除',
    );
    if (!confirmed || !mounted) return;
    await services.python.stop();
    await services.embeddingModel.delete();
    if (services.settings.settings.ragEnabled) {
      await services.python.ensureStarted(
        supportDirectory: services.database.rootDirectory,
        settings: services.settings.settings,
      );
    }
    if (!mounted) return;
    setState(() {});
    AppToast.show(context, '已删除本地嵌入模型，检索将使用全文索引。', type: AppToastType.success);
  }

  Widget _agentSection(BuildContext context, AppSettings settings) {
    final store = AppScope.servicesOf(context).settings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _heading(context, 'Agent 与安全', '控制运行时预算、工具权限与自动化行为。'),
        const SizedBox(height: 16),
        _SettingsCard(
          child: Column(
            children: [
              _label(context, '工具确认策略'),
              _ChoiceRow(
                value: settings.approvalMode,
                options: const {
                  'risky': '高风险操作确认',
                  'all': '所有写操作确认',
                  'never': '从不确认（谨慎）',
                },
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(approvalMode: value)),
              ),
              const SizedBox(height: 16),
              _SliderRow(
                label: '单次运行最大轮数',
                value: settings.agentMaxTurns.toDouble(),
                min: 4,
                max: 60,
                divisions: 28,
                labelText: context.tr('${settings.agentMaxTurns} 轮'),
                onChanged: (value) => store.patch(
                  (s) => s.copyWith(agentMaxTurns: value.round()),
                ),
              ),
              _SliderRow(
                label: '单次运行 Token 预算',
                value: (settings.agentTokenBudget / 1000).clamp(10, 200),
                min: 10,
                max: 200,
                divisions: 38,
                labelText: '${(settings.agentTokenBudget / 1000).round()}k',
                onChanged: (value) => store.patch(
                  (s) => s.copyWith(agentTokenBudget: (value * 1000).round()),
                ),
              ),
              const SizedBox(height: 8),
              _SwitchRow(
                title: '自动压缩上下文',
                description: '长对话中保留约束与近况，压缩早期内容',
                value: settings.contextCompaction,
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(contextCompaction: value)),
              ),
              _SwitchRow(
                title: '启用子 Agent',
                description: '把研究、会议、写作等任务分派给专家角色',
                value: settings.multiAgentEnabled,
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(multiAgentEnabled: value)),
              ),
              _SwitchRow(
                title: '自动识别时间承诺',
                description: '从笔记与对话中发现待办/会议，先询问再创建',
                value: settings.autoExtractEvents,
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(autoExtractEvents: value)),
              ),
              _SwitchRow(
                title: '允许网络工具',
                description: '网页读取与联网搜索；内容会标记为不可信数据',
                value: settings.networkToolsEnabled,
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(networkToolsEnabled: value)),
              ),
              _SwitchRow(
                title: '允许本地命令执行',
                description: '极高风险，仅在你明确需要时开启；每次调用仍需确认',
                value: settings.shellEnabled,
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(shellEnabled: value)),
              ),
              const SizedBox(height: 8),
              _label(context, '用户自定义指令'),
              TextField(
                controller: _instructions,
                maxLines: 4,
                decoration: InputDecoration(
                  hintText: context.tr('例如：回答时先给结论；不要使用「赋能/抓手」这类词…'),
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: () async {
                    await store.patch(
                      (s) => s.copyWith(
                        customInstructions: _instructions?.text.trim(),
                      ),
                    );
                    if (context.mounted) {
                      AppToast.show(context, '已保存', type: AppToastType.success);
                    }
                  },
                  child: const Text('保存指令'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _integrationSection(BuildContext context, AppSettings settings) {
    final store = AppScope.servicesOf(context).settings;
    final services = AppScope.servicesOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _heading(context, '通知与日历', '把笔记里的承诺变成系统提醒与日历事件。'),
        const SizedBox(height: 16),
        _SettingsCard(
          child: Column(
            children: [
              _SwitchRow(
                title: '启用提醒',
                description: Platform.isMacOS
                    ? '任务到点时发送系统通知，横幅样式可在系统设置中调整'
                    : '任务到点时发送常驻通知，需手动关闭',
                value: settings.notificationsEnabled,
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(notificationsEnabled: value)),
              ),
              const SizedBox(height: 8),
              _label(context, '日历/提醒来源'),
              _ChoiceRow(
                value: settings.calendarProvider,
                options: const {
                  'system': '系统日历/提醒',
                  'ics': '导出 .ics',
                  'none': '仅应用内',
                },
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(calendarProvider: value)),
              ),
              const SizedBox(height: 16),
              _SliderRow(
                label: '默认提前提醒',
                value: settings.defaultReminderOffset.toDouble(),
                min: 0,
                max: 120,
                divisions: 24,
                labelText: context.tr('${settings.defaultReminderOffset} 分钟'),
                onChanged: (value) => store.patch(
                  (s) => s.copyWith(defaultReminderOffset: value.round()),
                ),
              ),
              const SizedBox(height: 14),
              _permissionBlock(context, services),
            ],
          ),
        ),
      ],
    );
  }

  /// Shows what the system already allows instead of only offering a button
  /// that silently does nothing once the user has answered the prompt.
  Widget _permissionBlock(BuildContext context, AppServices services) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final supported = PlatformInfo.detect().supportsSystemCalendar;
    final status = _permissions;
    final granted = status?.anyCalendarAccess ?? false;
    final decided =
        status != null && (status.calendarDecided || status.remindersDecided);
    final title = !supported
        ? '系统提醒不可用'
        : granted
        ? '已授权系统提醒'
        : decided
        ? '系统提醒被拒绝'
        : '尚未授权系统提醒';
    final description = !supported
        ? '当前平台会把提醒导出为 .ics 文件，或在应用内提示。'
        : granted
        ? '带时间的任务会同时写入系统「提醒事项」，到点由系统通知你。'
        : decided
        ? '任务仍会保存在应用内。你可以在「系统设置 › 隐私与安全性 › 提醒事项」中重新允许 OpenNote。'
        : '授权后，带时间的任务会同时写入系统「提醒事项」，关闭应用也不会漏掉。';
    final color = !supported
        ? palette.textTertiary
        : granted
        ? palette.success
        : decided
        ? palette.warning
        : palette.textSecondary;
    final icon = !supported
        ? Icons.info_outline_rounded
        : granted
        ? Icons.verified_rounded
        : decided
        ? Icons.gpp_maybe_rounded
        : Icons.lock_outline_rounded;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: palette.surfaceSunken,
        borderRadius: BorderRadius.circular(AppTokens.radiusMD),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 15, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  description,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: palette.textTertiary,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
          if (supported && !granted)
            FilledButton.tonal(
              onPressed: () => _requestSystemPermissions(services),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 30),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                textStyle: theme.textTheme.labelSmall,
              ),
              child: const Text('授权'),
            ),
          if (supported && !granted && decided)
            TextButton(
              onPressed: _openSystemPermissionSettings,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 30),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                textStyle: theme.textTheme.labelSmall,
              ),
              child: const Text('系统设置'),
            ),
          if (supported)
            IconButton(
              tooltip: context.tr('重新检查权限'),
              onPressed: _loadPermissions,
              visualDensity: VisualDensity.compact,
              icon: Icon(
                Icons.refresh_rounded,
                size: 15,
                color: palette.textTertiary,
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _requestSystemPermissions(AppServices services) async {
    final ok = await services.system.requestCalendarPermissions();
    await _loadPermissions();
    if (!mounted) return;
    AppToast.show(
      context,
      ok ? '已获得系统提醒权限' : '未获得权限，可在系统设置中手动允许',
      type: ok ? AppToastType.success : AppToastType.warning,
    );
  }

  Future<void> _openSystemPermissionSettings() async {
    if (!Platform.isMacOS) return;
    await launchUrl(
      Uri.parse(
        'x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders',
      ),
    );
  }

  Widget _mediaSection(BuildContext context, AppSettings settings) {
    final store = AppScope.servicesOf(context).settings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _heading(context, '音视频导入', '本地转录与格式化偏好；首次使用会自动安装所需引擎。'),
        const SizedBox(height: 16),
        _SettingsCard(
          child: Column(
            children: [
              _label(context, 'Whisper 模型'),
              _ChoiceRow(
                value: settings.mediaModel,
                options: const {
                  'tiny': 'Tiny（最快）',
                  'base': 'Base（推荐）',
                  'small': 'Small（更准）',
                  'medium': 'Medium（最准）',
                },
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(mediaModel: value)),
              ),
              const SizedBox(height: 16),
              _label(context, '默认识别语言'),
              DropdownButtonFormField<String>(
                key: ValueKey(settings.transcriptionLanguage),
                initialValue: normalizeTranscriptionLanguage(
                  settings.transcriptionLanguage,
                ),
                isExpanded: true,
                menuMaxHeight: 320,
                decoration: const InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Icons.translate_rounded, size: 18),
                ),
                items: [
                  for (final language in transcriptionLanguages)
                    DropdownMenuItem(
                      value: language.code,
                      child: Text(language.label),
                    ),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  store.patch((s) => s.copyWith(transcriptionLanguage: value));
                },
              ),
              const SizedBox(height: 6),
              Text(
                '音视频和录音转笔记默认使用该语言；Whisper 支持 99 种语言。',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: context.palette.textTertiary,
                ),
              ),
              const SizedBox(height: 16),
              _label(context, '整理强度'),
              _ChoiceRow(
                value: settings.mediaFormatMode,
                options: const {
                  MediaFormatModes.smart: '智能优化',
                  MediaFormatModes.balanced: '平衡',
                  MediaFormatModes.verbatim: '逐字稿',
                },
                tooltips: {
                  MediaFormatModes.smart: context.tr(
                    '合并、拆分、整理结构、润色、去除口头语/重复/语气词等，会总结要点、提取决议/待办，内容可能发生变化',
                  ),
                  MediaFormatModes.balanced: context.tr('兼具内容的原汁原味与结构优化，提升可读性'),
                  MediaFormatModes.verbatim: context.tr('可读性较差，无任何内容改动'),
                },
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(mediaFormatMode: value)),
              ),
              const SizedBox(height: 8),
              _SwitchRow(
                title: '保留时间戳',
                description: '在转写结果中标注时间点，便于回看',
                value: settings.mediaTimestamps,
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(mediaTimestamps: value)),
              ),
              _SwitchRow(
                title: '启用硬件加速',
                description: '自动检测 Metal / CUDA / VideoToolbox 等',
                value: settings.mediaGpu,
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(mediaGpu: value)),
              ),
              _SwitchRow(
                title: '自动安装引擎工具',
                description: '缺少 ffmpeg / yt-dlp / whisper.cpp 时尝试自动补齐',
                value: settings.autoInstallTools,
                onChanged: (value) =>
                    store.patch((s) => s.copyWith(autoInstallTools: value)),
              ),
              const SizedBox(height: 8),
              _label(context, '从浏览器导入 Cookie（用于需要登录的网站）'),
              _ChoiceRow(
                value: settings.cookieBrowser ?? 'none',
                options: const {
                  'none': '不使用',
                  'chrome': 'Chrome',
                  'safari': 'Safari',
                  'edge': 'Edge',
                  'firefox': 'Firefox',
                },
                onChanged: (value) => store.patch(
                  (s) =>
                      s.copyWith(cookieBrowser: value == 'none' ? null : value),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _dataSection(BuildContext context, AppSettings settings) {
    final services = AppScope.servicesOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _heading(context, '数据与用量', '所有笔记与索引都在本地；这里可以查看用量与维护数据。'),
        const SizedBox(height: 16),
        _SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FutureBuilder<Map<String, int>>(
                future: services.usageDao.totals(),
                builder: (context, snapshot) {
                  final data = snapshot.data ?? const {};
                  return Row(
                    children: [
                      Icon(
                        Icons.data_usage_rounded,
                        size: 17,
                        color: context.palette.brandStrong,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '累计 ${Formats.tokens(data['total'] ?? 0)} tokens · '
                        '${data['runs'] ?? 0} 次运行',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () async {
                      final path = services.database.rootDirectory.path;
                      if (PlatformInfo.detect().isDesktop) {
                        await launchUrl(Uri.file(path));
                      } else {
                        await Clipboard.setData(ClipboardData(text: path));
                        if (context.mounted) {
                          AppToast.show(context, '数据目录已复制到剪贴板');
                        }
                      }
                    },
                    icon: const Icon(Icons.folder_open_rounded, size: 16),
                    label: const Text('打开数据目录'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final settings = services.settings.exportForBackup();
                      await Clipboard.setData(ClipboardData(text: settings));
                      if (context.mounted) {
                        AppToast.show(
                          context,
                          '设置备份已复制（不含 API Key）',
                          type: AppToastType.success,
                        );
                      }
                    },
                    icon: const Icon(Icons.copy_all_rounded, size: 16),
                    label: const Text('复制设置备份'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      await services.noteService.emptyTrash();
                      if (context.mounted) {
                        AppToast.show(
                          context,
                          '回收站已清空',
                          type: AppToastType.success,
                        );
                      }
                    },
                    icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                    label: const Text('清空回收站'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final count = await services.indexer.indexAll(
                        force: true,
                      );
                      if (context.mounted) {
                        AppToast.show(
                          context,
                          '已重建 $count 篇索引',
                          type: AppToastType.success,
                        );
                      }
                    },
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('重建检索索引'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '数据目录：${services.database.rootDirectory.path}',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: context.palette.textTertiary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _exportLocationCard(context, settings),
      ],
    );
  }

  Widget _exportLocationCard(BuildContext context, AppSettings settings) {
    final palette = context.palette;
    final services = AppScope.servicesOf(context);
    final target = services.system.exportDirectory;
    final isDefault = ExportLocation.isDefault(settings.exportDirectory);
    final path = target?.path ?? '（无法确定下载目录）';
    return _SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.download_rounded,
                size: 17,
                color: palette.brandStrong,
              ),
              const SizedBox(width: 8),
              Text('导出位置', style: Theme.of(context).textTheme.titleSmall),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: isDefault ? palette.surfaceSunken : palette.brandSoft,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  isDefault ? '下载目录（默认）' : '自定义',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    fontSize: 9,
                    color: isDefault
                        ? palette.textTertiary
                        : palette.brandStrong,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '导出的 PDF、日历文件会直接写进这个文件夹；保存对话的 zip 时，系统面板也默认打开这里。',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: palette.textSecondary,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: palette.surfaceSunken,
              borderRadius: BorderRadius.circular(AppTokens.radiusSM),
              border: Border.all(color: palette.border),
            ),
            child: SelectableText(
              path,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: palette.textSecondary,
                fontFamily: AppTokens.monoFamily,
                fontSize: 10.5,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: PlatformInfo.detect().isDesktop
                    ? _pickExportDirectory
                    : null,
                icon: const Icon(Icons.folder_open_rounded, size: 16),
                label: const Text('选择文件夹'),
              ),
              OutlinedButton.icon(
                onPressed: target == null
                    ? null
                    : () async {
                        final ok = await services.system.openPath(target.path);
                        if (!ok && context.mounted) {
                          AppToast.show(
                            context,
                            '无法打开这个文件夹',
                            type: AppToastType.warning,
                          );
                        }
                      },
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text('打开文件夹'),
              ),
              if (!isDefault)
                TextButton(
                  onPressed: () async {
                    await services.settings.patch(
                      (s) => s.copyWith(exportDirectory: ''),
                    );
                    if (context.mounted) {
                      AppToast.show(
                        context,
                        '已恢复为「下载」目录',
                        type: AppToastType.success,
                      );
                    }
                  },
                  child: const Text('恢复默认'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _pickExportDirectory() async {
    final services = AppScope.servicesOf(context);
    final current = services.system.exportDirectory;
    Uri? picked;
    try {
      picked = await FilePicker.pickDirectory(
        dialogTitle: '选择导出位置',
        initialDirectory: current?.path,
      );
    } catch (_) {
      picked = null;
    }
    if (picked == null || !mounted) return;
    if (picked.scheme != 'file') {
      AppToast.show(context, '这个位置无法直接写入，请选择本地文件夹', type: AppToastType.warning);
      return;
    }
    final path = picked.toFilePath();
    await services.settings.patch((s) => s.copyWith(exportDirectory: path));
    if (mounted) {
      AppToast.show(context, '导出位置已改为 $path', type: AppToastType.success);
    }
  }

  Widget _aboutSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _heading(context, '关于 OpenNote', '智能笔记 Agent Harness'),
        const SizedBox(height: 18),
        _SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.asset(
                      'assets/images/app_icon.png',
                      width: 52,
                      height: 52,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        AppInfo.label,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        'v${AppInfo.version} · build ${AppInfo.build}',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: context.palette.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'OpenNote 把笔记、检索、记忆、任务与自动化交给一个可审计的 Agent Harness。'
                '模型通过原生工具调用操作数据；高风险动作需要你的确认。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.palette.textSecondary,
                  height: 1.7,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '跨平台 · 可扩展 · 开源许可 Apache-2.0',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: context.palette.textTertiary,
                ),
              ),
              const SizedBox(height: 16),
              Divider(height: 1, color: context.palette.border),
              const SizedBox(height: 14),
              _label(context, '友情链接'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _AboutLink(
                    icon: Icons.code_rounded,
                    label: 'GitHub',
                    url: _githubUrl,
                  ),
                  _AboutLink(
                    icon: Icons.public_rounded,
                    label: '官网',
                    url: _websiteUrl,
                  ),
                  _AboutLink(
                    icon: Icons.menu_book_rounded,
                    label: '官方文档',
                    url: _docsUrl,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _AboutUpdateCard(updates: AppScope.servicesOf(context).updates),
        const SizedBox(height: 12),
        const _DiagnosticsCard(),
      ],
    );
  }

  Widget _heading(BuildContext context, String title, String subtitle) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.displaySmall),
        const SizedBox(height: 4),
        Text(
          subtitle,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: context.palette.textSecondary),
        ),
      ],
    );
  }

  Widget _label(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: Theme.of(
        context,
      ).textTheme.labelLarge?.copyWith(color: context.palette.textSecondary),
    ),
  );

  Future<void> _addPreset(AiProviderConfig preset) async {
    final store = AppScope.servicesOf(context).settings;
    if (store.settings.providers.any((provider) => provider.id == preset.id)) {
      AppToast.show(
        context,
        '${preset.name} 已在列表中，展开即可修改。',
        type: AppToastType.warning,
      );
      return;
    }
    await store.upsertProvider(preset);
    if (store.settings.activeProviderId == null) {
      await store.setActiveProvider(preset.id);
    }
    if (!mounted) return;
    setState(() => _expandedProviderIds.add(preset.id));
    AppToast.show(
      context,
      '已添加 ${preset.name}，展开填写 API Key。',
      type: AppToastType.success,
    );
  }

  Future<void> _addProvider() async {
    final draft = await showDialog<_ProviderDraft>(
      context: context,
      builder: (context) => const _ProviderDialog(),
    );
    if (draft == null) return;
    final store = AppScope.servicesOf(context).settings;
    final config = AiProviderConfig(
      id: 'custom_${DateTime.now().millisecondsSinceEpoch}',
      name: draft.name,
      protocol: draft.protocol,
      baseUrl: draft.baseUrl,
      defaultModel: draft.model,
      apiKey: draft.apiKey,
    );
    await store.upsertProvider(config);
    await store.setActiveProvider(config.id);
    if (mounted) {
      setState(() => _expandedProviderIds.add(config.id));
      AppToast.show(context, '已添加 ${draft.name}', type: AppToastType.success);
    }
  }
}

class _SettingsNavItem extends StatelessWidget {
  const _SettingsNavItem({
    required this.section,
    required this.selected,
    required this.onTap,
    this.showDot = false,
  });

  final _SettingsSection section;
  final bool selected;
  final bool showDot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (icon, label) = switch (section) {
      _SettingsSection.ai => (Icons.auto_awesome_rounded, 'AI 服务'),
      _SettingsSection.general => (Icons.tune_rounded, '通用'),
      _SettingsSection.memory => (Icons.psychology_alt_outlined, '记忆'),
      _SettingsSection.retrieval => (Icons.manage_search_rounded, '检索与知识库'),
      _SettingsSection.agent => (Icons.shield_outlined, 'Agent 与安全'),
      _SettingsSection.integrations => (
        Icons.event_available_outlined,
        '通知与日历',
      ),
      _SettingsSection.media => (Icons.movie_outlined, '音视频导入'),
      _SettingsSection.data => (Icons.storage_outlined, '数据与用量'),
      _SettingsSection.about => (Icons.info_outline_rounded, '关于'),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTokens.radiusSM),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? palette.brandSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(AppTokens.radiusSM),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 17,
                color: selected ? palette.brandStrong : palette.textSecondary,
              ),
              const SizedBox(width: 9),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: selected
                        ? palette.brandStrong
                        : palette.textSecondary,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              if (showDot) ...[
                const SizedBox(width: 6),
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: palette.brand,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _LocalEmbeddingModelCard extends StatelessWidget {
  const _LocalEmbeddingModelCard({
    required this.model,
    required this.rebuildProgress,
    required this.onDownload,
    required this.onCancel,
    required this.onDelete,
  });

  final LocalEmbeddingModel model;
  final ValueListenable<EmbeddingJobProgress> rebuildProgress;
  final Future<void> Function() onDownload;
  final VoidCallback onCancel;
  final Future<void> Function() onDelete;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return _SettingsCard(
      child: ListenableBuilder(
        listenable: Listenable.merge([model, rebuildProgress]),
        builder: (context, _) {
          final selected = model.selectedVariant;
          final state = model.state;
          final installed = model.installed;
          final other = model.installedVariant;
          final downloading = state == LocalEmbeddingModelState.downloading;
          final job = rebuildProgress.value;
          final rebuilding = job.running;
          final (icon, color) = rebuilding
              ? (Icons.autorenew_rounded, palette.brandStrong)
              : downloading
              ? (Icons.cloud_download_rounded, palette.brandStrong)
              : installed
              ? (Icons.check_circle_rounded, palette.success)
              : state == LocalEmbeddingModelState.error
              ? (Icons.error_outline_rounded, palette.danger)
              : (Icons.cloud_download_outlined, palette.textSecondary);
          final subtitle = downloading
              ? '正在下载 ${selected.label}…'
              : installed
              ? '${selected.label} 已就绪，约 '
                    '${_megabytes(selected.bytes)} MB。'
              : state == LocalEmbeddingModelState.error
              ? (model.error ?? '下载失败，请重试。')
              : other != null
              ? '当前生效：${other.label}（约 ${_megabytes(other.bytes)} MB）。'
                    '已选择 ${selected.label}（约 ${_megabytes(selected.bytes)} MB），'
                    '下载并切换后会重建向量索引。'
              : '未安装。当前使用全文检索；选择版本后下载即可启用本地向量。';
          final action = rebuilding
              ? const SizedBox.shrink()
              : switch (state) {
                  LocalEmbeddingModelState.downloading => TextButton(
                    onPressed: onCancel,
                    child: const Text('取消'),
                  ),
                  LocalEmbeddingModelState.ready => TextButton(
                    onPressed: () => unawaited(onDelete()),
                    child: const Text('删除'),
                  ),
                  LocalEmbeddingModelState.error => FilledButton.tonal(
                    onPressed: () => unawaited(onDownload()),
                    child: const Text('重试'),
                  ),
                  LocalEmbeddingModelState.absent => FilledButton.tonalIcon(
                    onPressed: () => unawaited(onDownload()),
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: Text(
                      other != null && other.id != selected.id
                          ? '下载并切换'
                          : '下载模型',
                    ),
                  ),
                };
          final info = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 18, color: color),
                  const SizedBox(width: 10),
                  Text('本地嵌入模型', style: Theme.of(context).textTheme.titleSmall),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: palette.textTertiary,
                  height: 1.5,
                ),
              ),
            ],
          );
          return LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 360;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (narrow) ...[
                    info,
                    const SizedBox(height: 10),
                    Align(alignment: Alignment.centerLeft, child: action),
                  ] else
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: info),
                        const SizedBox(width: 8),
                        action,
                      ],
                    ),
                  const SizedBox(height: 12),
                  Text(
                    '模型版本',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: palette.textTertiary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final variant in model.variants)
                        _ModelVariantChip(
                          label:
                              '${variant.label} · '
                              '${_megabytes(variant.bytes)} MB',
                          active: variant.id == model.installedVariant?.id,
                          selected: variant.id == selected.id,
                          enabled: !downloading && !rebuilding,
                          onTap: () => model.selectVariant(variant),
                        ),
                    ],
                  ),
                  if (downloading) ...[
                    const SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: model.progress,
                        minHeight: 4,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${_megabytes(model.receivedBytes)} / '
                            '${_megabytes(model.totalBytes)} MB',
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: palette.textTertiary),
                          ),
                        ),
                        Text(
                          '${(model.progress * 100).round()}%',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: palette.textTertiary),
                        ),
                      ],
                    ),
                  ],
                  if (rebuilding) ...[
                    const SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: job.fraction ?? 0,
                        minHeight: 4,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '正在重建向量索引…',
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: palette.textTertiary),
                          ),
                        ),
                        Text(
                          '${job.done} / ${job.total}',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: palette.textTertiary),
                        ),
                      ],
                    ),
                  ],
                ],
              );
            },
          );
        },
      ),
    );
  }

  static String _megabytes(int bytes) =>
      (bytes / 1024 / 1024).toStringAsFixed(0);
}

class _ModelVariantChip extends StatelessWidget {
  const _ModelVariantChip({
    required this.label,
    required this.active,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool active;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final highlighted = active || selected;
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(AppTokens.radiusFull),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: active
              ? palette.brandSoft
              : selected
              ? palette.surface
              : palette.surfaceSunken,
          borderRadius: BorderRadius.circular(AppTokens.radiusFull),
          border: Border.all(
            color: highlighted ? palette.brand : palette.border,
            width: selected && !active ? 1.4 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (active) ...[
              Icon(
                Icons.check_circle_rounded,
                size: 13,
                color: palette.brandStrong,
              ),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: highlighted
                    ? palette.brandStrong
                    : palette.textSecondary,
                fontWeight: highlighted ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
            if (active) ...[
              const SizedBox(width: 5),
              Text(
                '当前',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: palette.brandStrong,
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ] else if (selected) ...[
              const SizedBox(width: 5),
              Text(
                '已选择',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: palette.brandStrong,
                  fontSize: 9,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusLG),
        border: Border.all(color: palette.border),
      ),
      child: child,
    );
  }
}

class _AboutLink extends StatelessWidget {
  const _AboutLink({
    required this.icon,
    required this.label,
    required this.url,
  });

  final IconData icon;
  final String label;
  final String url;

  Future<void> _open(BuildContext context) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (context.mounted) {
        AppToast.show(context, '无法打开 $url', type: AppToastType.warning);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: () => _open(context),
      icon: Icon(icon, size: 15),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        visualDensity: VisualDensity.compact,
        foregroundColor: context.palette.textSecondary,
        side: BorderSide(color: context.palette.border),
      ),
    );
  }
}

class _AboutUpdateCard extends StatelessWidget {
  const _AboutUpdateCard({required this.updates});

  final UpdateController updates;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: updates,
      builder: (context, _) {
        final release = updates.release;
        final state = updates.state;
        return _SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: context.palette.brandSoft,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(
                      Icons.system_update_alt_rounded,
                      size: 19,
                      color: context.palette.brandStrong,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              '软件更新',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            const SizedBox(width: 8),
                            _UpdateStatusChip(state: state),
                          ],
                        ),
                        Text(
                          '当前版本 ${updates.currentVersion}',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: context.palette.textTertiary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (state == UpdateState.checking)
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    TextButton.icon(
                      onPressed: updates.isBusy
                          ? null
                          : () => updates.checkForUpdate(),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('检查更新'),
                    ),
                ],
              ),
              if (state == UpdateState.upToDate) ...[
                const SizedBox(height: 12),
                _UpdateMessage(
                  icon: Icons.check_circle_outline_rounded,
                  color: context.palette.success,
                  text: '已经是最新版本。',
                ),
              ],
              if (state == UpdateState.error && release == null) ...[
                const SizedBox(height: 12),
                _UpdateMessage(
                  icon: Icons.error_outline_rounded,
                  color: context.palette.danger,
                  text:
                      '${updates.error ?? '检查更新失败，请稍后重试。'}\n'
                      '检查更新会先访问 OpenNote 更新服务，不可用时回落到 GitHub；'
                      '如果当前网络访问不了，可以稍后再试。'
                      '这不影响笔记、Cici 和本地引擎的正常使用。',
                ),
              ],
              if (release != null) ...[
                const SizedBox(height: 14),
                _releasePanel(context, release),
              ],
              const SizedBox(height: 10),
              Divider(height: 1, color: context.palette.border),
              const SizedBox(height: 6),
              _SwitchRow(
                title: '自动检查更新',
                description:
                    '每次启动时从 OpenNote 更新服务检查新版本（GitHub 作为备用更新源），有更新会在窗口边角提示',
                value: updates.autoCheck,
                onChanged: (value) => updates.setAutoCheck(value),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _releasePanel(BuildContext context, AppRelease release) {
    final palette = context.palette;
    final state = updates.state;
    final hasInstaller = release.hasInstaller;
    final size = release.assetSize > 0
        ? ' · ${(release.assetSize / 1024 / 1024).toStringAsFixed(1)} MB'
        : '';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surfaceSunken,
        borderRadius: BorderRadius.circular(AppTokens.radiusMD),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.new_releases_outlined, size: 16, color: palette.brand),
              const SizedBox(width: 6),
              Text(
                '发现 v${release.version}',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: palette.brandStrong,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${Formats.date(release.publishedAt)}$size',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
                ),
              ),
            ],
          ),
          if (release.notes.isNotEmpty) ...[
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 180),
              child: SingleChildScrollView(
                child: MarkdownBody(
                  data: release.notes,
                  selectable: true,
                  onTapLink: (text, href, title) async {
                    final uri = Uri.tryParse(href ?? '');
                    if (uri != null) {
                      await launchUrl(
                        uri,
                        mode: LaunchMode.externalApplication,
                      );
                    }
                  },
                  styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context))
                      .copyWith(
                        p: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: palette.textSecondary,
                          height: 1.55,
                        ),
                        h1: Theme.of(context).textTheme.titleSmall,
                        h2: Theme.of(context).textTheme.titleSmall,
                        h3: Theme.of(context).textTheme.labelLarge,
                        listBullet: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(
                              color: palette.textSecondary,
                              height: 1.55,
                            ),
                        code: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: palette.textPrimary,
                          backgroundColor: palette.surface,
                          fontFamily: 'JetBrainsMono',
                        ),
                        a: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: palette.brandStrong,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          if (state == UpdateState.downloading) ...[
            LinearProgressIndicator(
              value: updates.totalBytes > 0 ? updates.progress : null,
              minHeight: 5,
              borderRadius: BorderRadius.circular(99),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _downloadLabel(),
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: updates.cancelDownload,
                  child: const Text('取消'),
                ),
              ],
            ),
          ] else
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (state == UpdateState.downloaded) ...[
                  FilledButton.icon(
                    onPressed: updates.openDownloaded,
                    icon: const Icon(Icons.folder_open_rounded, size: 16),
                    label: const Text('打开安装包'),
                  ),
                  if (updates.installerOpened)
                    Text(
                      '安装包已打开，按提示完成安装。',
                      style: Theme.of(
                        context,
                      ).textTheme.labelSmall?.copyWith(color: palette.success),
                    ),
                ] else if (state == UpdateState.error) ...[
                  FilledButton.icon(
                    onPressed: updates.downloadAndInstall,
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('重试下载'),
                  ),
                ] else ...[
                  FilledButton.icon(
                    onPressed: updates.downloadAndInstall,
                    icon: Icon(
                      hasInstaller
                          ? Icons.download_rounded
                          : Icons.open_in_new_rounded,
                      size: 16,
                    ),
                    label: Text(hasInstaller ? '下载并安装' : '打开发布页'),
                  ),
                ],
                if (hasInstaller)
                  TextButton(
                    onPressed: updates.openReleasePage,
                    child: const Text('查看发布页'),
                  ),
              ],
            ),
          if (state == UpdateState.error && updates.error != null) ...[
            const SizedBox(height: 8),
            _UpdateMessage(
              icon: Icons.error_outline_rounded,
              color: palette.danger,
              text: updates.error!,
            ),
          ],
          if (state == UpdateState.downloaded) ...[
            const SizedBox(height: 8),
            Text(
              '保存位置：${updates.downloadedPath}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
            ),
          ],
        ],
      ),
    );
  }

  String _downloadLabel() {
    final percent = (updates.progress * 100).clamp(0, 100).round();
    final speed = updates.speedMbps > 0
        ? ' · ${updates.speedMbps.toStringAsFixed(1)} MB/s'
        : '';
    if (updates.totalBytes <= 0) return '正在下载$speed';
    final received = (updates.receivedBytes / 1024 / 1024).toStringAsFixed(1);
    final total = (updates.totalBytes / 1024 / 1024).toStringAsFixed(1);
    return '下载中 $percent% · $received / $total MB$speed';
  }
}

class _DiagnosticsCard extends StatefulWidget {
  const _DiagnosticsCard();

  @override
  State<_DiagnosticsCard> createState() => _DiagnosticsCardState();
}

class _DiagnosticsCardState extends State<_DiagnosticsCard> {
  bool _exporting = false;

  Future<void> _openFolder() async {
    final directory = AppLogger.instance.logDirectory;
    if (directory == null) {
      AppToast.show(context, '日志目录尚未初始化', type: AppToastType.warning);
      return;
    }
    final opened = await AppScope.servicesOf(
      context,
    ).system.openPath(directory.path);
    if (!opened && mounted) {
      AppToast.show(context, '无法打开日志文件夹', type: AppToastType.warning);
    }
  }

  Future<void> _export() async {
    if (_exporting) return;
    final services = AppScope.servicesOf(context);
    setState(() => _exporting = true);
    try {
      final file = await DiagnosticsExporter.exportLog();
      if (!mounted) return;
      await services.system.revealPath(file.path);
      if (!mounted) return;
      AppToast.show(
        context,
        '诊断日志已导出：${file.path}',
        type: AppToastType.success,
      );
    } catch (error) {
      if (mounted) {
        AppToast.show(context, '导出诊断日志失败：$error', type: AppToastType.warning);
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Widget _action({
    required Widget icon,
    required String label,
    required VoidCallback? onPressed,
  }) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: icon,
      label: Text(label),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        visualDensity: VisualDensity.compact,
        foregroundColor: context.palette.textSecondary,
        side: BorderSide(color: context.palette.border),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final logPath = AppLogger.instance.logFilePath;
    return _SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: palette.brandSoft,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  Icons.receipt_long_rounded,
                  size: 19,
                  color: palette.brandStrong,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('诊断日志', style: Theme.of(context).textTheme.titleSmall),
                    Text(
                      '跨平台错误记录 · 自动脱敏',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.textTertiary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            '遇到崩溃、模型下载或转录失败时，导出日志并附在反馈里。'
            'API Key、Token 和带密码的代理地址会自动隐藏。',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: palette.textSecondary,
              height: 1.6,
            ),
          ),
          if (logPath != null) ...[
            const SizedBox(height: 10),
            SelectableText(
              '当前日志：$logPath',
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _action(
                icon: const Icon(Icons.folder_open_rounded, size: 15),
                label: '打开日志文件夹',
                onPressed: _openFolder,
              ),
              _action(
                icon: _exporting
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.ios_share_rounded, size: 15),
                label: _exporting ? '正在导出…' : '导出诊断日志',
                onPressed: _exporting ? null : _export,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _UpdateStatusChip extends StatelessWidget {
  const _UpdateStatusChip({required this.state});

  final UpdateState state;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (state) {
      UpdateState.idle => ('未检查', context.palette.textTertiary),
      UpdateState.checking => ('检查中', context.palette.brand),
      UpdateState.upToDate => ('已是最新', context.palette.success),
      UpdateState.available => ('有新版本', context.palette.brand),
      UpdateState.downloading => ('下载中', context.palette.brand),
      UpdateState.downloaded => ('已下载', context.palette.success),
      UpdateState.error => ('失败', context.palette.danger),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(AppTokens.radiusFull),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontSize: 9,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _UpdateMessage extends StatelessWidget {
  const _UpdateMessage({
    required this.icon,
    required this.color,
    required this.text,
  });

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: SelectableText(
            text,
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: color, height: 1.5),
          ),
        ),
      ],
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.description,
    required this.value,
    required this.onChanged,
  });
  final String title;
  final String description;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.bodyMedium),
                Text(
                  description,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: context.palette.textTertiary,
                  ),
                ),
              ],
            ),
          ),
          Switch.adaptive(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.labelText,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String labelText;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final labelStyle = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: context.palette.textSecondary);
    final valueStyle = Theme.of(
      context,
    ).textTheme.labelSmall?.copyWith(color: context.palette.textTertiary);
    final slider = Slider(
      value: value.clamp(min, max).toDouble(),
      min: min,
      max: max,
      divisions: divisions,
      onChanged: onChanged,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // The card is much narrower than the window when the settings pane is
        // squeezed by the Cici dock. A fixed 160px label plus a 56px value
        // leaves ~40px for the track, which shrinks to a floating thumb. Put
        // the label and value on their own row and give the slider the full
        // width instead.
        if (constraints.maxWidth < 420) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: Text(label, style: labelStyle)),
                  Text(
                    labelText,
                    textAlign: TextAlign.right,
                    style: valueStyle,
                  ),
                ],
              ),
              slider,
            ],
          );
        }
        return Row(
          children: [
            SizedBox(width: 160, child: Text(label, style: labelStyle)),
            Expanded(child: slider),
            SizedBox(
              width: 56,
              child: Text(
                labelText,
                textAlign: TextAlign.right,
                style: valueStyle,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    required this.value,
    required this.options,
    required this.onChanged,
    this.tooltips = const {},
  });

  final String value;
  final Map<String, String> options;
  final Map<String, String> tooltips;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [for (final entry in options.entries) _option(context, entry)],
    );
  }

  Widget _option(BuildContext context, MapEntry<String, String> entry) {
    final palette = context.palette;
    final chip = InkWell(
      onTap: () => onChanged(entry.key),
      borderRadius: BorderRadius.circular(AppTokens.radiusFull),
      child: AnimatedContainer(
        duration: AppTokens.motionFast,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: entry.key == value ? palette.brandSoft : palette.surfaceSunken,
          borderRadius: BorderRadius.circular(AppTokens.radiusFull),
          border: Border.all(
            color: entry.key == value
                ? palette.brand.withValues(alpha: 0.4)
                : palette.border,
          ),
        ),
        child: Text(
          entry.value,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: entry.key == value
                ? palette.brandStrong
                : palette.textSecondary,
            fontWeight: entry.key == value ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
    final tooltip = tooltips[entry.key];
    if (tooltip == null || tooltip.isEmpty) return chip;
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 350),
      showDuration: const Duration(seconds: 6),
      constraints: const BoxConstraints(maxWidth: 340),
      child: chip,
    );
  }
}

class _ProviderDraft {
  const _ProviderDraft({
    required this.name,
    required this.baseUrl,
    required this.model,
    required this.apiKey,
    required this.protocol,
  });
  final String name;
  final String baseUrl;
  final String model;
  final String apiKey;
  final AiProtocol protocol;
}

class _ProviderDialog extends StatefulWidget {
  const _ProviderDialog();

  @override
  State<_ProviderDialog> createState() => _ProviderDialogState();
}

class _ProviderDialogState extends State<_ProviderDialog> {
  final TextEditingController _name = TextEditingController(text: '自定义服务');
  final TextEditingController _baseUrl = TextEditingController(
    text: 'https://api.example.com',
  );
  final TextEditingController _model = TextEditingController();
  final TextEditingController _key = TextEditingController();
  AiProtocol _protocol = AiProtocol.openaiCompatible;

  @override
  void dispose() {
    _name.dispose();
    _baseUrl.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppDialog(
      title: '添加自定义提供商',
      description: '支持 OpenAI 兼容、OpenAI Responses 或 Anthropic 接口。',
      maxWidth: 520,
      child: Column(
        children: [
          TextField(
            controller: _name,
            decoration: InputDecoration(labelText: context.tr('名称')),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<AiProtocol>(
            initialValue: _protocol,
            decoration: InputDecoration(labelText: context.tr('协议')),
            items: const [
              DropdownMenuItem(
                value: AiProtocol.openaiCompatible,
                child: Text('OpenAI 兼容（/chat/completions）'),
              ),
              DropdownMenuItem(
                value: AiProtocol.openAiResponses,
                child: Text('OpenAI Responses（/responses）'),
              ),
              DropdownMenuItem(
                value: AiProtocol.anthropic,
                child: Text('Anthropic Messages'),
              ),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _protocol = value);
            },
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _baseUrl,
            decoration: const InputDecoration(
              labelText: 'Base URL',
              hintText: 'https://api.example.com',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _model,
            decoration: InputDecoration(
              labelText: context.tr('默认模型'),
              hintText: 'model-name',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _key,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'API Key'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            if (_name.text.trim().isEmpty ||
                _baseUrl.text.trim().isEmpty ||
                _model.text.trim().isEmpty) {
              return;
            }
            Navigator.of(context).pop(
              _ProviderDraft(
                name: _name.text.trim(),
                baseUrl: _baseUrl.text.trim(),
                model: _model.text.trim(),
                apiKey: _key.text.trim(),
                protocol: _protocol,
              ),
            );
          },
          child: const Text('添加'),
        ),
      ],
    );
  }
}
