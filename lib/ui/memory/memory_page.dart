// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart' hide Text;
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';

import '../../app/app_scope.dart';
import '../../agent/memory/memory_dedupe.dart';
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
  bool _findingDuplicates = false;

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
                OutlinedButton.icon(
                  onPressed: _findingDuplicates ? null : _findDuplicates,
                  icon: _findingDuplicates
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.content_copy_rounded, size: 16),
                  label: const Text('查找重复'),
                ),
                const SizedBox(width: 8),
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

  /// Groups active memories by embedding and lets the user fold each group
  /// into one. Never merges silently: the whole point is that the user sees
  /// what is being combined.
  Future<void> _findDuplicates() async {
    if (_findingDuplicates) return;
    final services = AppScope.servicesOf(context);
    final mode = services.settings.settings.embeddingMode;
    final available = mode == 'local'
        ? services.python.isRunning
        : mode == 'remote' && services.embeddingClient.remoteAvailable;
    if (!available) {
      AppToast.show(
        context,
        mode == 'off' ? '查重需要嵌入模型，请先在 设置 → 检索 中启用' : '嵌入模型还没就绪，请等本地引擎启动后再试',
        type: AppToastType.warning,
      );
      return;
    }
    setState(() => _findingDuplicates = true);
    try {
      final groups = await services.memoryService.duplicateGroups();
      if (!mounted) return;
      if (groups.isEmpty) {
        AppToast.show(context, '没有发现重复记忆', type: AppToastType.success);
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (context) => _DuplicateDialog(groups: groups),
      );
      await _load(silent: true);
    } finally {
      if (mounted) setState(() => _findingDuplicates = false);
    }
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

/// Review sheet for semantic duplicates. Each group is one claim written a few
/// different ways; the user picks which memory keeps the id, sees the merged
/// text before it is written, and can ask the model to rewrite it.
class _DuplicateDialog extends StatefulWidget {
  const _DuplicateDialog({required this.groups});

  final List<MemoryDuplicateGroup> groups;

  @override
  State<_DuplicateDialog> createState() => _DuplicateDialogState();
}

class _DuplicateDialogState extends State<_DuplicateDialog> {
  late final List<_DuplicateDraft> _all = [
    for (final group in widget.groups)
      _DuplicateDraft(
        group,
        AppScope.servicesOf(context).memoryService.combinedContentKeepingFirst(
          group.memories,
          group.recommended.id,
        ),
      ),
  ];
  late final List<_DuplicateDraft> _drafts = [..._all];
  bool _busy = false;
  int _rewriteDone = 0;
  int _rewriteTotal = 0;

  @override
  void dispose() {
    // Controllers of already-merged groups stay alive until the dialog closes:
    // a widget that is disposed this frame may still hold the controller.
    for (final draft in _all) {
      draft.dispose();
    }
    super.dispose();
  }

  Future<void> _merge(_DuplicateDraft draft) async {
    if (_busy) return;
    final services = AppScope.servicesOf(context);
    setState(() => _busy = true);
    try {
      final merged = await services.memoryService.merge(
        keepId: draft.keepId,
        mergedIds: draft.group.memories.map((m) => m.id),
        content: draft.content.text,
      );
      if (!mounted) return;
      if (merged == null) {
        AppToast.show(context, '合并失败，请重试', type: AppToastType.error);
        return;
      }
      setState(() {
        _drafts.remove(draft);
      });
      AppToast.show(
        context,
        '已合并 ${draft.group.memories.length} 条记忆',
        type: AppToastType.success,
      );
      if (_drafts.isEmpty && mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _mergeAll() async {
    if (_busy) return;
    final services = AppScope.servicesOf(context);
    setState(() => _busy = true);
    var mergedGroups = 0;
    try {
      for (final draft in [..._drafts]) {
        final merged = await services.memoryService.merge(
          keepId: draft.keepId,
          mergedIds: draft.group.memories.map((m) => m.id),
          content: draft.content.text,
        );
        if (merged != null) mergedGroups++;
      }
      if (!mounted) return;
      setState(_drafts.clear);
      AppToast.show(
        context,
        '已合并 $mergedGroups 组重复记忆',
        type: AppToastType.success,
      );
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rewrite(_DuplicateDraft draft) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final text = await AppScope.servicesOf(
        context,
      ).memoryService.rewriteMergedContent(draft.group.memories);
      if (!mounted) return;
      if (text == null) {
        AppToast.show(context, '模型暂不可用，已保留去重拼接稿', type: AppToastType.warning);
        return;
      }
      draft.content.text = text;
      setState(() {});
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Rewrites every group in one pass, three at a time so a 16-group dialog
  /// does not take a minute per rewrite round trip.
  Future<void> _rewriteAll() async {
    if (_busy || _drafts.isEmpty) return;
    final services = AppScope.servicesOf(context);
    setState(() {
      _busy = true;
      _rewriteDone = 0;
      _rewriteTotal = _drafts.length;
    });
    final pending = [..._drafts];
    var failures = 0;
    Future<void> worker() async {
      while (pending.isNotEmpty) {
        final draft = pending.removeAt(0);
        final text = await services.memoryService.rewriteMergedContent(
          draft.group.memories,
        );
        if (!mounted) return;
        if (text == null) {
          failures++;
          continue;
        }
        setState(() {
          draft.content.text = text;
          _rewriteDone++;
        });
      }
    }

    try {
      await Future.wait([for (var i = 0; i < 3; i++) worker()]);
      if (!mounted) return;
      if (failures == _rewriteTotal) {
        AppToast.show(context, '模型暂不可用，已保留去重拼接稿', type: AppToastType.warning);
      } else if (failures > 0) {
        AppToast.show(
          context,
          '已重写 $_rewriteDone 组，$failures 组失败',
          type: AppToastType.warning,
        );
      } else {
        AppToast.show(
          context,
          '已重写 $_rewriteDone 组',
          type: AppToastType.success,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _rewriteDone = 0;
          _rewriteTotal = 0;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppDialog(
      title: '查找重复记忆',
      description: '这些记忆说的是同一件事，只是措辞不同。先「重写」把重复表述合成一段，再选一条保留合并，其余会被归档。',
      maxWidth: 720,
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('稍后处理'),
        ),
        FilledButton.tonalIcon(
          onPressed: _busy ? null : _rewriteAll,
          icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
          label: Text(
            _rewriteTotal > 0
                ? '重写中 $_rewriteDone/$_rewriteTotal'
                : '全部重写（${_drafts.length} 组）',
          ),
        ),
        if (_drafts.length > 1)
          OutlinedButton(
            onPressed: _busy ? null : _mergeAll,
            child: Text('全部合并（${_drafts.length} 组）'),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final draft in _drafts)
            Padding(
              // The 4px inset keeps the card border off the scroll view's clip
              // edge: flush against it the right border is clipped to nothing.
              padding: const EdgeInsets.only(bottom: 12, right: 4),
              child: Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 12, 12),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(AppTokens.radiusMD),
                  border: Border.all(color: palette.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: palette.brandSoft,
                            borderRadius: BorderRadius.circular(
                              AppTokens.radiusSM,
                            ),
                          ),
                          child: Text(
                            _kindName(draft.group.kind),
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color: palette.brandStrong,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${draft.group.memories.length} 条 · 点击行选择保留项',
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: palette.textTertiary),
                          ),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: _busy ? null : () => _rewrite(draft),
                          icon: const Icon(
                            Icons.auto_fix_high_rounded,
                            size: 15,
                          ),
                          label: const Text('重写'),
                        ),
                        const SizedBox(width: 6),
                        OutlinedButton(
                          onPressed: _busy ? null : () => _merge(draft),
                          child: const Text('合并这组'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    for (final memory in draft.group.memories)
                      _DuplicateMember(
                        memory: memory,
                        keep: memory.id == draft.keepId,
                        onTap: _busy
                            ? null
                            : () => setState(() {
                                draft.keepId = memory.id;
                                // Rebuild the preview so the chosen keeper
                                // leads the merged text.
                                draft.content.text =
                                    AppScope.servicesOf(
                                      context,
                                    ).memoryService.combinedContentKeepingFirst(
                                      draft.group.memories,
                                      memory.id,
                                    );
                              }),
                      ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: draft.content,
                      maxLines: 3,
                      style: Theme.of(context).textTheme.bodySmall,
                      decoration: InputDecoration(
                        labelText: context.tr('合并后的内容'),
                        alignLabelWithHint: true,
                        isDense: true,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DuplicateMember extends StatelessWidget {
  const _DuplicateMember({
    required this.memory,
    required this.keep,
    required this.onTap,
  });

  final Memory memory;
  final bool keep;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTokens.radiusSM),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                keep
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 15,
                color: keep ? palette.brandStrong : palette.textTertiary,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    memory.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: keep ? palette.brandStrong : palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    memory.content,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DuplicateDraft {
  _DuplicateDraft(this.group, String preview)
    : keepId = group.recommended.id,
      content = TextEditingController(text: preview);

  final MemoryDuplicateGroup group;
  String keepId;
  final TextEditingController content;

  void dispose() => content.dispose();
}
