// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/material.dart' hide Text;
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';

import '../../app/app_scope.dart';
import '../../domain/memory.dart';
import '../components/app_dialog.dart';
import '../components/app_toast.dart';
import '../components/empty_state.dart';
import '../shell/section_body.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';

class MemoryPage extends StatefulWidget {
  const MemoryPage({super.key});

  @override
  State<MemoryPage> createState() => _MemoryPageState();
}

class _MemoryPageState extends State<MemoryPage> implements SectionRefreshable {
  List<Memory> _memories = [];
  Map<String, int> _stats = {};
  MemoryLayer? _layer;
  String _query = '';
  bool _loading = true;
  bool _inFlight = false;

  /// Only the very first load may blank the body: an empty list is a loaded
  /// state, not a reason to show the spinner again on every dependency change.
  bool _hasLoaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!mounted || _inFlight) return;
    _inFlight = true;
    if (!silent && !_hasLoaded) setState(() => _loading = true);
    try {
      final services = AppScope.servicesOf(context);
      final memories = await services.memories.list(
        layer: _layer,
        status: MemoryStatus.active,
        query: _query.trim().isEmpty ? null : _query.trim(),
        limit: 300,
      );
      final stats = await services.memories.stats();
      if (!mounted) return;
      setState(() {
        _memories = memories;
        _stats = stats;
        _loading = false;
        _hasLoaded = true;
      });
    } finally {
      _inFlight = false;
    }
  }

  @override
  void refreshSection() {
    _load(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ColoredBox(
      color: palette.canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 24, 20, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '记忆中心',
                        style: Theme.of(context).textTheme.displaySmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Cici 对你和项目的长期理解，可随时查看、修正或忘记',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                FilledButton.icon(
                  onPressed: _addMemory,
                  icon: const Icon(Icons.add_rounded, size: 17),
                  label: const Text('添加记忆'),
                ),
              ],
            ),
          ),
          _buildStats(context),
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 12, 28, 10),
            child: Row(
              children: [
                SizedBox(
                  width: 280,
                  height: 34,
                  child: TextField(
                    onChanged: (value) {
                      _query = value;
                      _load();
                    },
                    style: Theme.of(context).textTheme.bodySmall,
                    decoration: InputDecoration(
                      hintText: context.tr('搜索记忆…'),
                      prefixIcon: Icon(Icons.search_rounded, size: 16),
                      contentPadding: EdgeInsets.symmetric(vertical: 0),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                _LayerFilter(
                  label: '全部',
                  selected: _layer == null,
                  onTap: () {
                    setState(() => _layer = null);
                    _load();
                  },
                ),
                for (final layer in MemoryLayer.values)
                  if (layer != MemoryLayer.working)
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: _LayerFilter(
                        label: _layerName(layer),
                        selected: _layer == layer,
                        onTap: () {
                          setState(() => _layer = layer);
                          _load();
                        },
                      ),
                    ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                : _memories.isEmpty
                ? const EmptyState(
                    icon: Icons.psychology_alt_outlined,
                    title: '还没有长期记忆',
                    description: '和 Cici 多聊几次，或手动添加你的偏好与项目背景',
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(28, 4, 28, 40),
                    itemCount: _memories.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) => _MemoryCard(
                      memory: _memories[index],
                      onEdit: () => _editMemory(_memories[index]),
                      onDelete: () async {
                        if (await showConfirmDialog(
                          context,
                          title: '忘记这条记忆？',
                          message: '删除后 Cici 将不再使用它。',
                          confirmLabel: '删除',
                          destructive: true,
                        )) {
                          await AppScope.servicesOf(
                            context,
                          ).memoryService.delete(_memories[index].id);
                          await _load();
                        }
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildStats(BuildContext context) {
    final palette = context.palette;
    final total = _stats.values.fold<int>(0, (sum, value) => sum + value);
    final items = [
      ('语义', _stats['semantic'] ?? 0, Icons.lightbulb_outline_rounded),
      ('情景', _stats['episodic'] ?? 0, Icons.history_rounded),
      ('经验', _stats['procedural'] ?? 0, Icons.school_outlined),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: palette.brandSoft,
              borderRadius: BorderRadius.circular(AppTokens.radiusMD),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.psychology_alt_rounded,
                  size: 16,
                  color: palette.brandStrong,
                ),
                const SizedBox(width: 6),
                Text(
                  '$total 条活跃记忆',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: palette.brandStrong,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          for (final item in items) ...[
            Icon(item.$3, size: 14, color: palette.textTertiary),
            const SizedBox(width: 4),
            Text(
              '${item.$1} ${item.$2}',
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
            ),
            const SizedBox(width: 14),
          ],
        ],
      ),
    );
  }

  Future<void> _addMemory() async {
    final draft = await showDialog<MemoryCandidate>(
      context: context,
      builder: (context) => const _MemoryEditorDialog(),
    );
    if (draft == null) return;
    await AppScope.servicesOf(context).memoryService.remember([draft]);
    await _load();
    if (mounted) AppToast.show(context, '记忆已保存', type: AppToastType.success);
  }

  Future<void> _editMemory(Memory memory) async {
    final draft = await showDialog<MemoryCandidate>(
      context: context,
      builder: (context) => _MemoryEditorDialog(memory: memory),
    );
    if (draft == null) return;
    await AppScope.servicesOf(context).memoryService.update(
      memory.id,
      title: draft.title,
      content: draft.content,
      importance: draft.importance,
    );
    await _load();
  }
}

class _MemoryCard extends StatelessWidget {
  const _MemoryCard({
    required this.memory,
    required this.onEdit,
    required this.onDelete,
  });

  final Memory memory;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final layerColor = switch (memory.layer) {
      MemoryLayer.semantic => palette.info,
      MemoryLayer.episodic => palette.accent,
      MemoryLayer.procedural => palette.brandStrong,
      MemoryLayer.working => palette.textTertiary,
    };
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusMD),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 4,
            height: 52,
            decoration: BoxDecoration(
              color: layerColor.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(4),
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
                      memory.title,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: layerColor.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        '${_layerName(memory.layer)} / ${_kindName(memory.kind)}',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: layerColor,
                          fontSize: 8.5,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  memory.content,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: palette.textSecondary,
                    height: 1.55,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Text(
                      '置信 ${(memory.confidence * 100).round()}%',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.textTertiary,
                        fontSize: 9.5,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '重要 ${(memory.importance * 100).round()}%',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.textTertiary,
                        fontSize: 9.5,
                      ),
                    ),
                    if (memory.tags.isNotEmpty) ...[
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          memory.tags.map((t) => '#$t').join(' '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: palette.brandStrong,
                                fontSize: 9.5,
                              ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: context.tr('编辑'),
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined, size: 15),
            visualDensity: VisualDensity.compact,
          ),
          IconButton(
            tooltip: context.tr('忘记'),
            onPressed: onDelete,
            icon: Icon(
              Icons.delete_outline_rounded,
              size: 15,
              color: palette.textTertiary,
            ),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

class _LayerFilter extends StatelessWidget {
  const _LayerFilter({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? palette.brandSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(AppTokens.radiusFull),
          border: Border.all(
            color: selected
                ? palette.brand.withValues(alpha: 0.35)
                : palette.border,
          ),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: selected ? palette.brandStrong : palette.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _MemoryEditorDialog extends StatefulWidget {
  const _MemoryEditorDialog({this.memory});
  final Memory? memory;

  @override
  State<_MemoryEditorDialog> createState() => _MemoryEditorDialogState();
}

class _MemoryEditorDialogState extends State<_MemoryEditorDialog> {
  late final TextEditingController _title = TextEditingController(
    text: widget.memory?.title ?? '',
  );
  late final TextEditingController _content = TextEditingController(
    text: widget.memory?.content ?? '',
  );
  late MemoryKind _kind = widget.memory?.kind ?? MemoryKind.fact;
  late MemoryLayer _layer = widget.memory?.layer ?? MemoryLayer.semantic;

  @override
  void dispose() {
    _title.dispose();
    _content.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppDialog(
      title: widget.memory == null ? '添加记忆' : '编辑记忆',
      maxWidth: 520,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _title,
            decoration: InputDecoration(labelText: context.tr('标题')),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _content,
            maxLines: 5,
            decoration: InputDecoration(
              labelText: context.tr('内容'),
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<MemoryLayer>(
                  initialValue: _layer,
                  isExpanded: true,
                  itemHeight: 44,
                  borderRadius: BorderRadius.circular(AppTokens.radiusMD),
                  decoration: InputDecoration(
                    labelText: context.tr('记忆层级'),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: MemoryLayer.semantic,
                      child: Text('语义'),
                    ),
                    DropdownMenuItem(
                      value: MemoryLayer.procedural,
                      child: Text('经验'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => _layer = value);
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<MemoryKind>(
                  initialValue: _kind,
                  isExpanded: true,
                  itemHeight: 44,
                  borderRadius: BorderRadius.circular(AppTokens.radiusMD),
                  decoration: InputDecoration(
                    labelText: context.tr('记忆类型'),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: MemoryKind.preference,
                      child: Text('偏好'),
                    ),
                    DropdownMenuItem(value: MemoryKind.fact, child: Text('事实')),
                    DropdownMenuItem(
                      value: MemoryKind.person,
                      child: Text('人物'),
                    ),
                    DropdownMenuItem(
                      value: MemoryKind.project,
                      child: Text('项目'),
                    ),
                    DropdownMenuItem(
                      value: MemoryKind.lesson,
                      child: Text('经验'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => _kind = value);
                  },
                ),
              ),
            ],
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
            if (_title.text.trim().isEmpty || _content.text.trim().isEmpty) {
              return;
            }
            Navigator.of(context).pop(
              MemoryCandidate(
                layer: _layer,
                kind: _kind,
                title: _title.text.trim(),
                content: _content.text.trim(),
                confidence: 0.9,
                importance: 0.7,
              ),
            );
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}

String _layerName(MemoryLayer layer) => switch (layer) {
  MemoryLayer.semantic => '语义',
  MemoryLayer.episodic => '情景',
  MemoryLayer.procedural => '经验',
  MemoryLayer.working => '工作',
};

String _kindName(MemoryKind kind) => switch (kind) {
  MemoryKind.preference => '偏好',
  MemoryKind.fact => '事实',
  MemoryKind.person => '人物',
  MemoryKind.project => '项目',
  MemoryKind.event => '事件',
  MemoryKind.routine => '习惯',
  MemoryKind.lesson => '经验',
  MemoryKind.constraint => '约束',
  MemoryKind.profile => '画像',
};
