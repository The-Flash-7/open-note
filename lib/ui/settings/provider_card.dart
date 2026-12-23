// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart' hide Text;
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';

import '../../ai/ai_client.dart';
import '../../ai/provider.dart';
import '../../domain/ai_provider.dart';
import '../components/app_dialog.dart';
import '../components/app_toast.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';

class ProviderCard extends StatefulWidget {
  const ProviderCard({
    super.key,
    required this.provider,
    required this.active,
    required this.onSetActive,
    required this.onSaved,
    required this.onRemoved,
    required this.expanded,
    required this.onExpansionChanged,
  });

  final AiProviderConfig provider;
  final bool active;
  final VoidCallback onSetActive;
  final ValueChanged<AiProviderConfig> onSaved;
  final VoidCallback onRemoved;

  /// Expansion lives in the settings page, not in this card: switching
  /// sections disposes the card, and local state used to make every provider
  /// spring open again when the user came back.
  final bool expanded;
  final ValueChanged<bool> onExpansionChanged;

  @override
  State<ProviderCard> createState() => _ProviderCardState();
}

class _ProviderCardState extends State<ProviderCard> {
  late final TextEditingController _name = TextEditingController(
    text: widget.provider.name,
  );
  late final TextEditingController _baseUrl = TextEditingController(
    text: widget.provider.baseUrl,
  );
  late final TextEditingController _model = TextEditingController(
    text: widget.provider.defaultModel,
  );
  late final TextEditingController _apiKey = TextEditingController(
    text: widget.provider.apiKey,
  );
  final TextEditingController _newModel = TextEditingController();
  late final TextEditingController _context = TextEditingController(
    text: widget.provider.contextWindow == null
        ? ''
        : ModelContextWindows.label(widget.provider.contextWindow!),
  );
  late List<AiModelInfo> _models = widget.provider.models;
  bool _showKey = false;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _baseUrl.dispose();
    _model.dispose();
    _apiKey.dispose();
    _context.dispose();
    _newModel.dispose();
    super.dispose();
  }

  bool get _expanded => widget.expanded;

  void _toggleExpanded() => widget.onExpansionChanged(!_expanded);

  AiProviderConfig get _current => widget.provider.copyWith(
    name: _name.text.trim(),
    baseUrl: _baseUrl.text.trim(),
    defaultModel: _model.text.trim(),
    apiKey: _apiKey.text.trim(),
    models: _models,
    contextWindow: ModelContextWindows.parse(_context.text),
  );

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      widget.onSaved(_current);
      if (mounted) {
        AppToast.show(
          context,
          '已保存 ${_name.text.trim()}',
          type: AppToastType.success,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _test() async {
    setState(() => _busy = true);
    try {
      final client = AiClient(_current);
      final ok = await client.testConnection();
      if (!mounted) return;
      AppToast.show(
        context,
        ok ? '连接成功，模型可用' : '连接未通过：请检查地址、Key 或模型名',
        type: ok ? AppToastType.success : AppToastType.warning,
      );
    } catch (error) {
      if (mounted) {
        AppToast.show(context, '连接失败：$error', type: AppToastType.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _fetchModels() async {
    setState(() => _busy = true);
    try {
      final fetched = await AiClient(_current).fetchModels();
      if (!mounted) return;
      setState(() {
        // A fetched list is authoritative: keeping old preset ids next to the
        // real ones was exactly what made a successful fetch look wrong. The
        // current model is the one exception — if the provider no longer lists
        // it, keep it selectable instead of silently changing the active model.
        final current = _model.text.trim();
        final fetchedIds = fetched.map((model) => model.id).toSet();
        final next = [...fetched];
        if (current.isNotEmpty && !fetchedIds.contains(current)) {
          next.insert(
            0,
            _modelInfo(current) ??
                AiModelInfo(
                  id: current,
                  contextWindow: ModelContextWindows.guess(current),
                ),
          );
        }
        _models = next;
        if (current.isEmpty || !next.any((model) => model.id == current)) {
          _model.text = fetched.first.id;
        }
      });
      // Persist immediately: the point of fetching is that the chat header can
      // switch to these models without another save round-trip.
      widget.onSaved(_current);
      if (!mounted) return;
      final selected = await showAppDialog<String>(
        context: context,
        title: '选择默认模型',
        maxWidth: 460,
        child: SizedBox(
          height: 360,
          child: ListView.builder(
            itemCount: fetched.length,
            itemBuilder: (context, index) {
              final model = fetched[index];
              return ListTile(
                dense: true,
                title: Text(model.label),
                subtitle: Text(
                  '${model.id} · 上下文 ${_windowLabel(model)} · '
                  '${model.supportsTools ? '支持工具' : '不支持工具'}',
                ),
                trailing: _model.text.trim() == model.id
                    ? const Icon(Icons.check_rounded, size: 18)
                    : null,
                onTap: () => Navigator.of(context).pop(model.id),
              );
            },
          ),
        ),
      );
      if (selected != null) {
        _model.text = selected;
        widget.onSaved(_current);
      }
      if (!mounted) return;
      AppToast.show(
        context,
        '已更新模型列表，共 ${fetched.length} 个可用模型',
        type: AppToastType.success,
      );
    } on AiProviderException catch (error) {
      if (mounted) {
        AppToast.show(
          context,
          '拉取模型失败：${error.message}',
          type: AppToastType.error,
        );
      }
    } catch (error) {
      if (mounted) {
        AppToast.show(context, '拉取模型失败：$error', type: AppToastType.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _addManualModel() {
    final id = _newModel.text.trim();
    if (id.isEmpty) return;
    if (_models.any((model) => model.id == id)) {
      AppToast.show(context, '模型列表中已经有 $id', type: AppToastType.warning);
      return;
    }
    setState(() {
      _models = [
        ..._models,
        AiModelInfo(id: id, contextWindow: ModelContextWindows.guess(id)),
      ];
      if (_model.text.trim().isEmpty) _model.text = id;
      _newModel.clear();
    });
  }

  void _removeModel(AiModelInfo model) {
    setState(() {
      _models = _models.where((m) => m.id != model.id).toList();
      if (_model.text.trim() == model.id) {
        _model.text = _models.isEmpty ? '' : _models.first.id;
      }
    });
  }

  /// What the picker shows for a model the provider did not describe.
  String _windowLabel(AiModelInfo model) {
    final window = model.contextWindow ?? ModelContextWindows.guess(model.id);
    return window == null ? '未知' : ModelContextWindows.label(window);
  }

  AiModelInfo? _modelInfo(String id) {
    for (final model in _models) {
      if (model.id == id) return model;
    }
    return null;
  }

  /// The limit the app will budget against, for the hint under the field.
  int get _effectiveWindow {
    final typed = ModelContextWindows.parse(_context.text);
    if (typed != null) return typed;
    final model = _model.text.trim();
    final declared = _modelInfo(model)?.contextWindow;
    if (declared != null && declared != AiProviderConfig.legacyContextWindow) {
      return declared;
    }
    final guessed = ModelContextWindows.guess(model);
    if (guessed != null && (declared == null || guessed > declared)) {
      return guessed;
    }
    return declared ?? guessed ?? AiProviderConfig.fallbackContextWindow;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final protocolLabel = switch (widget.provider.protocol) {
      AiProtocol.openaiCompatible => 'OpenAI 兼容',
      AiProtocol.openAiResponses => 'OpenAI Responses',
      AiProtocol.anthropic => 'Anthropic',
      AiProtocol.ollama => 'Ollama',
    };
    return AnimatedContainer(
      duration: AppTokens.motionFast,
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusLG),
        border: Border.all(
          color: widget.active
              ? palette.brand.withValues(alpha: 0.55)
              : palette.border,
          width: widget.active ? 1.4 : 1,
        ),
      ),
      child: Column(
        children: [
          InkWell(
            onTap: _toggleExpanded,
            borderRadius: BorderRadius.circular(AppTokens.radiusLG),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: widget.active
                          ? palette.brand
                          : palette.borderStrong,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              _name.text,
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: palette.surfaceSunken,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                protocolLabel,
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(
                                      color: palette.textTertiary,
                                      fontSize: 8.5,
                                    ),
                              ),
                            ),
                          ],
                        ),
                        Text(
                          widget.provider.defaultModel.isEmpty
                              ? '尚未选择模型'
                              : '${widget.provider.defaultModel} · ${widget.provider.baseUrl}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: palette.textTertiary,
                                fontSize: 10,
                              ),
                        ),
                      ],
                    ),
                  ),
                  if (!widget.active)
                    TextButton(
                      onPressed: widget.onSetActive,
                      child: const Text('设为当前'),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: palette.brandSoft,
                        borderRadius: BorderRadius.circular(
                          AppTokens.radiusFull,
                        ),
                      ),
                      child: Text(
                        '当前使用',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: palette.brandStrong,
                          fontSize: 9.5,
                        ),
                      ),
                    ),
                  IconButton(
                    tooltip: _expanded ? '收起' : '配置',
                    onPressed: _toggleExpanded,
                    icon: Icon(
                      _expanded
                          ? Icons.expand_less_rounded
                          : Icons.tune_rounded,
                      size: 17,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            firstChild: const SizedBox(width: double.infinity),
            secondChild: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Divider(height: 1, color: palette.border),
                  const SizedBox(height: 12),
                  _field(
                    context,
                    label: '显示名称',
                    controller: _name,
                    hint: '例如：DeepSeek',
                  ),
                  const SizedBox(height: 10),
                  _field(
                    context,
                    label: '接口地址',
                    controller: _baseUrl,
                    hint: 'https://api.deepseek.com',
                  ),
                  const SizedBox(height: 10),
                  _field(
                    context,
                    label: '默认模型',
                    controller: _model,
                    hint: '例如 deepseek-flash',
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _field(
                          context,
                          label: '上下文上限',
                          controller: _context,
                          hint: '留空自动判断，可写 1M / 128k',
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Padding(
                        padding: const EdgeInsets.only(top: 18),
                        child: Text(
                          '当前按 ${ModelContextWindows.label(_effectiveWindow)} 预算',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: palette.textTertiary,
                                fontSize: 10.5,
                              ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Text(
                        '模型列表',
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${_models.length}',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: palette.textTertiary,
                          fontSize: 10,
                        ),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: _busy ? null : _fetchModels,
                        icon: _busy
                            ? const SizedBox(
                                width: 12,
                                height: 12,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.6,
                                ),
                              )
                            : const Icon(Icons.sync_rounded, size: 15),
                        label: const Text('从服务商拉取'),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 30),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  if (_models.isEmpty)
                    Text(
                      '还没有模型。点「从服务商拉取」，或在下面手动添加模型 ID。',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.textTertiary,
                        height: 1.5,
                      ),
                    )
                  else
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final model in _models)
                          _modelChip(context, model, palette),
                      ],
                    ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _newModel,
                          style: Theme.of(context).textTheme.bodySmall,
                          onSubmitted: (_) => _addManualModel(),
                          decoration: InputDecoration(
                            hintText: context.tr('手动添加模型 ID，例如 deepseek-flash'),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: _addManualModel,
                        child: const Text('添加'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _apiKey,
                    obscureText: !_showKey,
                    style: Theme.of(context).textTheme.bodySmall,
                    decoration: InputDecoration(
                      labelText: context.tr('API Key'),
                      hintText: widget.provider.protocol == AiProtocol.ollama
                          ? context.tr('本地 Ollama 可留空')
                          : 'sk-…',
                      suffixIcon: IconButton(
                        onPressed: () => setState(() => _showKey = !_showKey),
                        icon: Icon(
                          _showKey
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                          size: 17,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      FilledButton(
                        onPressed: _busy ? null : _save,
                        child: Text(_busy ? '处理中…' : '保存'),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: _busy ? null : _test,
                        child: const Text('测试连接'),
                      ),
                      const Spacer(),
                      if (!widget.active)
                        TextButton(
                          onPressed: () async {
                            if (await showConfirmDialog(
                              context,
                              title: '删除「${widget.provider.name}」？',
                              message: '配置与本地保存的 Key 将被删除；当前使用的服务商不能删除。',
                              confirmLabel: '删除',
                              destructive: true,
                            )) {
                              widget.onRemoved();
                            }
                          },
                          style: TextButton.styleFrom(
                            foregroundColor: palette.danger,
                          ),
                          child: const Text('删除'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            crossFadeState: _expanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            duration: AppTokens.motionNormal,
          ),
        ],
      ),
    );
  }

  /// A model the provider offers. Tapping the label sets it as the default;
  /// the close button is a separate hit target, so removing a model never also
  /// selects it.
  Widget _modelChip(
    BuildContext context,
    AiModelInfo model,
    AppPalette palette,
  ) {
    final selected = _model.text.trim() == model.id;
    final label = model.name ?? model.id;
    return Tooltip(
      message: context.tr('${model.id}\n上下文 ${_windowLabel(model)}'),
      child: Container(
        decoration: BoxDecoration(
          color: selected ? palette.brandSoft : palette.surfaceSunken,
          borderRadius: BorderRadius.circular(AppTokens.radiusFull),
          border: Border.all(color: selected ? palette.brand : palette.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              onTap: () => setState(() => _model.text = model.id),
              borderRadius: BorderRadius.horizontal(
                left: Radius.circular(AppTokens.radiusFull),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(9, 5, 3, 5),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (selected) ...[
                      Icon(
                        Icons.check_circle_rounded,
                        size: 12,
                        color: palette.brandStrong,
                      ),
                      const SizedBox(width: 4),
                    ],
                    Text(
                      label,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: selected
                            ? palette.brandStrong
                            : palette.textSecondary,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        fontSize: 10.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            InkWell(
              onTap: () => _removeModel(model),
              borderRadius: BorderRadius.horizontal(
                right: Radius.circular(AppTokens.radiusFull),
              ),
              child: SizedBox(
                width: 26,
                height: 26,
                child: Icon(
                  Icons.close_rounded,
                  size: 13,
                  color: palette.textTertiary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(
    BuildContext context, {
    required String label,
    required TextEditingController controller,
    String? hint,
    ValueChanged<String>? onChanged,
  }) {
    return TextField(
      controller: controller,
      style: Theme.of(context).textTheme.bodySmall,
      onChanged: onChanged,
      decoration: InputDecoration(
        labelText: context.tr(label),
        hintText: hint == null ? null : context.tr(hint),
      ),
    );
  }
}
