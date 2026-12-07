// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart' hide Text;
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';

import '../../app/app_scope.dart';
import '../../domain/ai_provider.dart';
import '../../services/settings_store.dart';
import '../components/app_toast.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';

class OnboardingFlow extends StatefulWidget {
  const OnboardingFlow({super.key});

  @override
  State<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends State<OnboardingFlow> {
  int _step = 0;
  AiProviderConfig _preset = AiProviderPresets.deepSeek();
  late final TextEditingController _apiKey = TextEditingController();
  late final TextEditingController _baseUrl = TextEditingController(
    text: _preset.baseUrl,
  );
  late final TextEditingController _model = TextEditingController(
    text: _preset.defaultModel,
  );
  bool _busy = false;

  SettingsStore get _store => AppScope.servicesOf(context).settings;

  @override
  void dispose() {
    _apiKey.dispose();
    _baseUrl.dispose();
    _model.dispose();
    super.dispose();
  }

  void _selectPreset(AiProviderConfig preset) {
    setState(() {
      _preset = preset;
      _baseUrl.text = preset.baseUrl;
      _model.text = preset.defaultModel;
      _apiKey.clear();
    });
  }

  Future<void> _finishProvider() async {
    final base = _baseUrl.text.trim();
    final model = _model.text.trim();
    final key = _apiKey.text.trim();
    if (base.isEmpty || model.isEmpty) {
      AppToast.show(context, '请填写接口地址与模型', type: AppToastType.warning);
      return;
    }
    if (key.isEmpty && _preset.protocol != AiProtocol.ollama) {
      AppToast.show(
        context,
        '请填写 API Key，或选择 Ollama 本地模型',
        type: AppToastType.warning,
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final config = _preset.copyWith(
        baseUrl: base,
        defaultModel: model,
        apiKey: key,
        models: _preset.models,
      );
      await _store.upsertProvider(config);
      await _store.setActiveProvider(config.id);
      if (mounted) setState(() => _step = 2);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _complete() async {
    await _store.patch(
      (settings) => settings.copyWith(onboardingComplete: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Scaffold(
      backgroundColor: palette.canvas,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 900;
            return Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(28),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1040),
                  child: compact
                      ? Column(
                          children: [
                            _brand(context),
                            const SizedBox(height: 22),
                            _card(context),
                          ],
                        )
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            // The brand block used to sit against the window
                            // edge while the card kept its position, so the
                            // two columns looked unbalanced on 1100pt windows.
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(left: 120),
                                child: _brand(context),
                              ),
                            ),
                            const SizedBox(width: 48),
                            SizedBox(width: 480, child: _card(context)),
                          ],
                        ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _brand(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.asset(
                'assets/images/app_icon.png',
                width: 56,
                height: 56,
              ),
            ),
            const SizedBox(width: 14),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'OpenNote',
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  '智能笔记 Agent Harness',
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 34),
        Text(
          '让笔记不只是被保存，\n而是被理解、连接和执行。',
          style: Theme.of(context).textTheme.displaySmall?.copyWith(
            height: 1.35,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Cici 会读你的笔记、记住你的偏好、帮你整理与检索，\n并在你同意时创建待办、安排提醒。',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: palette.textSecondary,
            height: 1.8,
          ),
        ),
        const SizedBox(height: 28),
        for (final item in const [
          (Icons.lock_outline_rounded, '本地优先', '笔记、索引与记忆不离开你的电脑'),
          (Icons.auto_awesome_rounded, 'Agent 原生', '模型直接调用工具，而不是解析 JSON 文本'),
          (Icons.psychology_alt_outlined, '越用越懂你', '分层记忆与可审计的经验沉淀'),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: palette.brandSoft,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(item.$1, size: 16, color: palette.brandStrong),
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.$2,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      item.$3,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.textTertiary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _card(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(26),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppTokens.radius2XL),
        border: Border.all(color: palette.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 40,
            offset: const Offset(0, 16),
          ),
        ],
      ),
      child: AnimatedSwitcher(
        duration: AppTokens.motionNormal,
        child: switch (_step) {
          0 => _welcomeStep(context),
          1 => _providerStep(context),
          _ => _doneStep(context),
        },
      ),
    );
  }

  Widget _welcomeStep(BuildContext context) {
    return Column(
      key: const ValueKey(0),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _stepLabel(context, '01 / 03'),
        const SizedBox(height: 8),
        Text('开始之前', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 8),
        Text(
          'OpenNote 需要一个大模型服务来驱动 Cici。你可以使用云端 API，'
          '也可以在本地运行 Ollama。配置大约需要 1 分钟。',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: context.palette.textSecondary,
            height: 1.7,
          ),
        ),
        const SizedBox(height: 22),
        FilledButton(
          onPressed: () => setState(() => _step = 1),
          child: const Text('配置 AI 服务'),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () async {
            await _complete();
          },
          child: const Text('先跳过，稍后配置'),
        ),
      ],
    );
  }

  Widget _providerStep(BuildContext context) {
    final palette = context.palette;
    final presets = [
      AiProviderPresets.deepSeek(),
      AiProviderPresets.openAi(),
      AiProviderPresets.anthropic(),
      AiProviderPresets.ollama(),
    ];
    return Column(
      key: const ValueKey(1),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _stepLabel(context, '02 / 03'),
        const SizedBox(height: 8),
        Text('选择模型服务', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 6),
        Text(
          '推荐 DeepSeek（中文与工具调用均衡）或 Ollama（完全本地）。',
          style: Theme.of(
            context,
          ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final preset in presets)
              InkWell(
                onTap: () => _selectPreset(preset),
                borderRadius: BorderRadius.circular(AppTokens.radiusFull),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: _preset.id == preset.id
                        ? palette.brandSoft
                        : palette.surfaceSunken,
                    borderRadius: BorderRadius.circular(AppTokens.radiusFull),
                    border: Border.all(
                      color: _preset.id == preset.id
                          ? palette.brand.withValues(alpha: 0.4)
                          : palette.border,
                    ),
                  ),
                  child: Text(
                    preset.name,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: _preset.id == preset.id
                          ? palette.brandStrong
                          : palette.textSecondary,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _baseUrl,
          decoration: InputDecoration(labelText: context.tr('接口地址')),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _model,
          decoration: InputDecoration(labelText: context.tr('默认模型')),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _apiKey,
          obscureText: true,
          decoration: InputDecoration(
            labelText: 'API Key',
            hintText: _preset.protocol == AiProtocol.ollama ? '本地可留空' : 'sk-…',
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            FilledButton(
              onPressed: _busy ? null : _finishProvider,
              child: Text(_busy ? '保存中…' : '保存并继续'),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => setState(() => _step = 0),
              child: const Text('返回'),
            ),
            const Spacer(),
            TextButton(
              onPressed: () async {
                await _complete();
              },
              child: const Text('跳过'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'API Key 会存储在系统安全存储中。你也可以之后在设置里更换服务商。',
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: palette.textTertiary,
            fontSize: 9.5,
          ),
        ),
      ],
    );
  }

  Widget _doneStep(BuildContext context) {
    final palette = context.palette;
    final settings = _store.settings;
    return Column(
      key: const ValueKey(2),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _stepLabel(context, '03 / 03'),
        const SizedBox(height: 8),
        Text('最后几件事', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 6),
        Text(
          '这些选项随时可以在设置里修改。',
          style: Theme.of(
            context,
          ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
        ),
        const SizedBox(height: 16),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('启用长期记忆'),
          subtitle: const Text('Cici 会记住你的偏好、项目与经验'),
          value: settings.memoryEnabled,
          onChanged: (value) =>
              _store.patch((s) => s.copyWith(memoryEnabled: value)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('启用语义检索'),
          subtitle: const Text('在笔记库中做混合检索，回答时引用来源'),
          value: settings.ragEnabled,
          onChanged: (value) =>
              _store.patch((s) => s.copyWith(ragEnabled: value)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('识别时间承诺'),
          subtitle: const Text('从笔记中发现会议与待办，先询问再创建'),
          value: settings.autoExtractEvents,
          onChanged: (value) =>
              _store.patch((s) => s.copyWith(autoExtractEvents: value)),
        ),
        const SizedBox(height: 18),
        FilledButton(onPressed: _complete, child: const Text('进入 OpenNote')),
      ],
    );
  }

  Widget _stepLabel(BuildContext context, String text) => Text(
    text,
    style: Theme.of(context).textTheme.labelSmall?.copyWith(
      color: context.palette.brandStrong,
      letterSpacing: 1.2,
      fontWeight: FontWeight.w600,
    ),
  );
}
