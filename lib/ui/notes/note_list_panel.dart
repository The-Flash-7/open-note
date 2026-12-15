// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart' hide Text;
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';

import '../../app/app_state.dart';
import '../../domain/note.dart';
import '../components/app_dialog.dart';
import '../components/app_toast.dart';
import '../components/empty_state.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';
import 'category_manager.dart';
import 'document_import_dialog.dart';
import 'note_card.dart';
import 'notes_controller.dart';

class NoteListPanel extends StatefulWidget {
  const NoteListPanel({
    super.key,
    required this.controller,
    required this.appState,
    this.onOpenNote,
  });

  final NotesController controller;
  final AppState appState;
  final void Function(Note note)? onOpenNote;

  @override
  State<NoteListPanel> createState() => _NoteListPanelState();
}

class _NoteListPanelState extends State<NoteListPanel> {
  /// Header actions share one height so the multi-select button, the trash
  /// action and the "新建" button line up on a single baseline.
  static const double _headerActionSize = 34;

  final TextEditingController _searchController = TextEditingController();
  final Set<String> _checked = {};
  bool _selectionMode = false;

  Set<String> get _checkedIds {
    final visible = widget.controller.items.map((item) => item.id).toSet();
    return _checked.where(visible.contains).toSet();
  }

  bool get _allChecked =>
      widget.controller.items.isNotEmpty &&
      _checkedIds.length == widget.controller.items.length;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _enterSelection() {
    setState(() {
      _selectionMode = true;
      _checked.clear();
    });
  }

  void _exitSelection() {
    if (!_selectionMode && _checked.isEmpty) return;
    setState(() {
      _selectionMode = false;
      _checked.clear();
    });
  }

  void _toggleChecked(String id) {
    setState(() {
      if (!_checked.add(id)) _checked.remove(id);
    });
  }

  void _toggleAll() {
    final ids = widget.controller.items.map((item) => item.id).toSet();
    setState(() {
      if (_allChecked) {
        _checked.removeAll(ids);
      } else {
        _checked.addAll(ids);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final palette = context.palette;
        return ColoredBox(
          color: palette.sidebar,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(context),
              _buildSearch(context),
              _buildFilters(context),
              if (_selectionMode && widget.controller.items.isNotEmpty)
                _buildSelectionBar(context),
              Divider(height: 1, color: palette.border),
              Expanded(child: _buildList(context)),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context) {
    final palette = context.palette;
    final controller = widget.controller;
    final selectedCategory = controller.selectedCategory;
    final title = selectedCategory != null
        ? selectedCategory.name
        : switch (controller.filter) {
            NoteFilter.all => '所有笔记',
            NoteFilter.favorites => '收藏',
            NoteFilter.trash => '回收站',
          };
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  controller.loading
                      ? '正在加载…'
                      : controller.error != null
                      ? '加载失败：${controller.error}'
                      : _selectionMode
                      ? '已选 ${_checkedIds.length} 篇'
                      : selectedCategory != null
                      ? '分类 · ${controller.items.length} 篇笔记'
                      : '${controller.items.length} 篇笔记',
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
                ),
              ],
            ),
          ),
          if (controller.items.isNotEmpty || _selectionMode)
            IconButton(
              tooltip: _selectionMode ? '退出多选' : '多选',
              onPressed: _selectionMode ? _exitSelection : _enterSelection,
              style: IconButton.styleFrom(
                fixedSize: const Size.square(_headerActionSize),
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                backgroundColor: _selectionMode
                    ? palette.brandSoft
                    : palette.surface,
                side: BorderSide(
                  color: _selectionMode ? palette.brand : palette.border,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTokens.radiusSM),
                ),
              ),
              icon: Icon(
                _selectionMode ? Icons.close_rounded : Icons.checklist_rounded,
                size: 18,
                color: _selectionMode
                    ? palette.brandStrong
                    : palette.textSecondary,
              ),
            ),
          const SizedBox(width: 6),
          if (!_selectionMode && controller.filter == NoteFilter.trash)
            IconButton(
              tooltip: context.tr('清空回收站'),
              onPressed: () async {
                if (await showConfirmDialog(
                  context,
                  title: '清空回收站？',
                  message: '回收站中的笔记将被永久删除，无法恢复。',
                  confirmLabel: '永久删除',
                  destructive: true,
                )) {
                  await controller.emptyTrash();
                  _exitSelection();
                  if (context.mounted) {
                    AppToast.show(
                      context,
                      '回收站已清空',
                      type: AppToastType.success,
                    );
                  }
                }
              },
              style: IconButton.styleFrom(
                fixedSize: const Size.square(_headerActionSize),
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTokens.radiusSM),
                ),
              ),
              icon: const Icon(Icons.delete_sweep_outlined, size: 18),
            )
          else if (!_selectionMode)
            FilledButton(
              onPressed: () async {
                final note = await controller.create();
                if (note != null && context.mounted) {
                  widget.appState.selectNote(note.id);
                  widget.onOpenNote?.call(note);
                }
              },
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, _headerActionSize),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTokens.radiusSM),
                ),
                // The default label box follows the font's asymmetric
                // ascent/descent, which pushes CJK glyphs visually low.
                textStyle: Theme.of(
                  context,
                ).textTheme.labelMedium?.copyWith(height: 1),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.add_rounded, size: 17),
                  SizedBox(width: 6),
                  Text('新建'),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSearch(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 36),
        child: TextField(
          controller: _searchController,
          onChanged: (value) {
            _exitSelection();
            widget.controller.setQuery(value);
          },
          textAlignVertical: TextAlignVertical.center,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            height: 1.2,
            leadingDistribution: TextLeadingDistribution.even,
          ),
          strutStyle: const StrutStyle(
            fontSize: 12.5,
            height: 1.2,
            forceStrutHeight: true,
          ),
          decoration: InputDecoration(
            hintText: context.tr('搜索标题、内容…'),
            isDense: true,
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 17,
              color: palette.textTertiary,
            ),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 40,
              minHeight: 36,
            ),
            suffixIconConstraints: const BoxConstraints(
              minWidth: 32,
              minHeight: 36,
            ),
            suffixIcon: _searchController.text.isEmpty
                ? null
                : IconButton(
                    onPressed: () {
                      _exitSelection();
                      _searchController.clear();
                      widget.controller.setQuery('');
                      setState(() {});
                    },
                    icon: const Icon(Icons.close_rounded, size: 15),
                  ),
            contentPadding: const EdgeInsets.only(top: 6, bottom: 10),
            fillColor: palette.surface,
          ),
        ),
      ),
    );
  }

  Widget _buildFilters(BuildContext context) {
    final palette = context.palette;
    final controller = widget.controller;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      child: Row(
        children: [
          // The pills scroll instead of overflowing when the list is dragged
          // narrow, so the category and refresh actions always stay reachable.
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final filter in NoteFilter.values) ...[
                    _FilterPill(
                      label: switch (filter) {
                        NoteFilter.all => '全部',
                        NoteFilter.favorites => '收藏',
                        NoteFilter.trash => '回收站',
                      },
                      selected: controller.filter == filter,
                      onTap: () {
                        _exitSelection();
                        controller.setFilter(filter);
                        widget.appState.selectNote(null);
                      },
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: context.tr('按分类筛选'),
            padding: EdgeInsets.zero,
            iconSize: 17,
            icon: Icon(
              controller.categoryId == null
                  ? Icons.folder_outlined
                  : Icons.folder_rounded,
              size: 17,
              color: controller.categoryId == null
                  ? palette.textTertiary
                  : palette.brandStrong,
            ),
            onSelected: (value) async {
              _exitSelection();
              if (value == '__manage__') {
                await showCategoryManager(context, notes: controller);
                return;
              }
              await controller.setCategoryFilter(
                value == '__all__' ? null : value,
              );
            },
            itemBuilder: (context) => [
              PopupMenuItem<String>(
                value: '__all__',
                child: Row(
                  children: [
                    const Icon(Icons.folder_open_rounded, size: 15),
                    const SizedBox(width: 8),
                    const Text('全部分类'),
                    if (controller.categoryId != null) ...[
                      const Spacer(),
                      const Icon(Icons.check_rounded, size: 15),
                    ],
                  ],
                ),
              ),
              const PopupMenuDivider(),
              if (controller.orderedCategories.isEmpty)
                const PopupMenuItem<String>(
                  enabled: false,
                  value: '__empty__',
                  child: Text('还没有分类'),
                )
              else
                for (final category in controller.orderedCategories)
                  PopupMenuItem<String>(
                    value: category.id,
                    child: Row(
                      children: [
                        SizedBox(width: category.level * 14),
                        Icon(
                          category.level == 0
                              ? Icons.folder_rounded
                              : Icons.subdirectory_arrow_right_rounded,
                          size: 14,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            category.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text(
                          '${controller.categoryTotalNotes(category)}',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: palette.textTertiary),
                        ),
                        if (controller.categoryId == category.id) ...[
                          const SizedBox(width: 6),
                          const Icon(Icons.check_rounded, size: 15),
                        ],
                      ],
                    ),
                  ),
              const PopupMenuDivider(),
              const PopupMenuItem<String>(
                value: '__manage__',
                child: Row(
                  children: [
                    Icon(Icons.settings_outlined, size: 15),
                    SizedBox(width: 8),
                    Text('管理分类…'),
                  ],
                ),
              ),
            ],
          ),
          IconButton(
            tooltip: context.tr('刷新列表'),
            onPressed: controller.refresh,
            icon: Icon(
              Icons.refresh_rounded,
              size: 16,
              color: palette.textTertiary,
            ),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 28, height: 28),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }

  Widget _buildSelectionBar(BuildContext context) {
    final palette = context.palette;
    final controller = widget.controller;
    final notes = controller.items
        .where((note) => _checkedIds.contains(note.id))
        .toList();
    final trash = controller.filter == NoteFilter.trash;
    final allFavorite =
        notes.isNotEmpty && notes.every((note) => note.isFavorite);
    final allPinned = notes.isNotEmpty && notes.every((note) => note.isPinned);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: BoxDecoration(
          color: palette.brandSoft,
          borderRadius: BorderRadius.circular(AppTokens.radiusMD),
          border: Border.all(color: palette.brand.withValues(alpha: 0.26)),
        ),
        child: Row(
          children: [
            InkWell(
              onTap: _toggleAll,
              borderRadius: BorderRadius.circular(AppTokens.radiusSM),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
                child: Row(
                  children: [
                    _SelectionMark(
                      state: _allChecked
                          ? _SelectionState.all
                          : _checkedIds.isEmpty
                          ? _SelectionState.none
                          : _SelectionState.some,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _allChecked ? '取消全选' : '全选',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.brandStrong,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 2),
            Text(
              '${_checkedIds.length}',
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: palette.textSecondary),
            ),
            const Spacer(),
            if (trash) ...[
              _batchButton(
                icon: Icons.restore_rounded,
                tooltip: '恢复所选',
                onTap: _checkedIds.isEmpty ? null : _batchRestore,
              ),
              _batchButton(
                icon: Icons.delete_forever_outlined,
                tooltip: '永久删除所选',
                danger: true,
                onTap: _checkedIds.isEmpty ? null : _batchDelete,
              ),
            ] else ...[
              _batchButton(
                icon: allFavorite
                    ? Icons.star_rounded
                    : Icons.star_border_rounded,
                tooltip: allFavorite ? '取消收藏所选' : '收藏所选',
                active: allFavorite,
                onTap: _checkedIds.isEmpty ? null : _batchFavorite,
              ),
              _batchButton(
                icon: allPinned
                    ? Icons.push_pin_rounded
                    : Icons.push_pin_outlined,
                tooltip: allPinned ? '取消置顶所选' : '置顶所选',
                active: allPinned,
                onTap: _checkedIds.isEmpty ? null : _batchPin,
              ),
              _batchButton(
                icon: Icons.drive_file_move_outline,
                tooltip: '移动所选到分类',
                onTap: _checkedIds.isEmpty ? null : _batchMove,
              ),
              _batchButton(
                icon: Icons.delete_outline_rounded,
                tooltip: '删除所选',
                danger: true,
                onTap: _checkedIds.isEmpty ? null : _batchDelete,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _batchButton({
    required IconData icon,
    required String tooltip,
    required Future<void> Function()? onTap,
    bool danger = false,
    bool active = false,
  }) {
    final palette = context.palette;
    return IconButton(
      tooltip: tooltip,
      onPressed: onTap == null ? null : () => onTap(),
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 27, height: 27),
      icon: Icon(
        icon,
        size: 16,
        color: onTap == null
            ? palette.textTertiary.withValues(alpha: 0.45)
            : danger
            ? palette.danger
            : active
            ? palette.accent
            : palette.brandStrong,
      ),
    );
  }

  Future<void> _batchFavorite() async {
    final notes = widget.controller.items
        .where((note) => _checkedIds.contains(note.id))
        .toList();
    if (notes.isEmpty) return;
    final value = !notes.every((note) => note.isFavorite);
    await widget.controller.setFavoriteMany(
      notes.map((note) => note.id),
      value,
    );
    if (!mounted) return;
    AppToast.show(
      context,
      value ? '已收藏 ${notes.length} 篇笔记' : '已取消收藏 ${notes.length} 篇笔记',
      type: AppToastType.success,
    );
  }

  Future<void> _batchPin() async {
    final notes = widget.controller.items
        .where((note) => _checkedIds.contains(note.id))
        .toList();
    if (notes.isEmpty) return;
    final value = !notes.every((note) => note.isPinned);
    await widget.controller.setPinnedMany(notes.map((note) => note.id), value);
    if (!mounted) return;
    AppToast.show(
      context,
      value ? '已置顶 ${notes.length} 篇笔记' : '已取消置顶 ${notes.length} 篇笔记',
      type: AppToastType.success,
    );
  }

  Future<void> _batchDelete() async {
    final ids = _checkedIds;
    if (ids.isEmpty) return;
    final selectedId = widget.controller.selected?.id;
    final trash = widget.controller.filter == NoteFilter.trash;
    final confirmed = await showConfirmDialog(
      context,
      title: trash ? '永久删除所选笔记？' : '删除所选笔记？',
      message: trash
          ? '${ids.length} 篇笔记将被永久删除，无法恢复。'
          : '${ids.length} 篇笔记将被移入回收站，可以随时恢复。',
      confirmLabel: trash ? '永久删除' : '移入回收站',
      destructive: trash,
    );
    if (!confirmed) return;
    if (trash) {
      await widget.controller.hardDeleteMany(ids);
    } else {
      await widget.controller.deleteMany(ids);
    }
    if (!mounted) return;
    if (selectedId != null && ids.contains(selectedId)) {
      widget.appState.selectNote(null);
    }
    _exitSelection();
    AppToast.show(
      context,
      trash ? '已永久删除 ${ids.length} 篇笔记' : '已移入回收站 ${ids.length} 篇笔记',
      type: AppToastType.success,
    );
  }

  Future<void> _batchRestore() async {
    final ids = _checkedIds;
    if (ids.isEmpty) return;
    await widget.controller.restoreMany(ids);
    if (!mounted) return;
    _exitSelection();
    AppToast.show(context, '已恢复 ${ids.length} 篇笔记', type: AppToastType.success);
  }

  Future<void> _batchMove() async {
    final ids = _checkedIds;
    if (ids.isEmpty) return;
    final categoryId = await _pickCategory();
    if (categoryId == null) return;
    await widget.controller.moveManyToCategory(
      ids,
      categoryId == '__none__' ? null : categoryId,
    );
    if (!mounted) return;
    _exitSelection();
    AppToast.show(
      context,
      categoryId == '__none__'
          ? '已取消 ${ids.length} 篇笔记的分类'
          : '已移动 ${ids.length} 篇笔记',
      type: AppToastType.success,
    );
  }

  Future<String?> _pickCategory() async {
    final controller = widget.controller;
    return showAppDialog<String>(
      context: context,
      title: '移动到分类',
      description: '所选笔记会统一移动到目标分类。',
      maxWidth: 420,
      child: SizedBox(
        height: 340,
        child: ListView(
          children: [
            ListTile(
              leading: const Icon(Icons.folder_off_outlined, size: 18),
              title: const Text('未分类'),
              onTap: () => Navigator.of(context).pop('__none__'),
            ),
            const Divider(height: 1),
            for (final category in controller.orderedCategories)
              ListTile(
                leading: Padding(
                  padding: EdgeInsets.only(left: category.level * 12),
                  child: Icon(
                    category.level == 0
                        ? Icons.folder_rounded
                        : Icons.subdirectory_arrow_right_rounded,
                    size: 17,
                  ),
                ),
                title: Text(category.name),
                trailing: Text(
                  '${controller.categoryTotalNotes(category)}',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: context.palette.textTertiary,
                  ),
                ),
                onTap: () => Navigator.of(context).pop(category.id),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
      ],
    );
  }

  Widget _buildList(BuildContext context) {
    final controller = widget.controller;
    if (controller.loading && controller.items.isEmpty) {
      return ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: 7,
        itemBuilder: (context, index) => const Padding(
          padding: EdgeInsets.symmetric(vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppSkeleton(width: 160, height: 14),
              SizedBox(height: 8),
              AppSkeleton(width: double.infinity, height: 10),
              SizedBox(height: 6),
              AppSkeleton(width: 220, height: 10),
            ],
          ),
        ),
      );
    }
    if (controller.items.isEmpty) {
      return EmptyState(
        icon: controller.filter == NoteFilter.trash
            ? Icons.delete_outline_rounded
            : Icons.sticky_note_2_outlined,
        title: controller.filter == NoteFilter.trash
            ? '回收站是空的'
            : controller.query.isNotEmpty
            ? '没有找到相关笔记'
            : '还没有笔记',
        description: controller.filter == NoteFilter.trash
            ? '删除的笔记会先放在这里'
            : controller.query.isNotEmpty
            ? '试试其他关键词，或让 Cici 帮你找'
            : '写下第一条想法，或让 Cici 帮你整理',
        action: controller.filter == NoteFilter.all && controller.query.isEmpty
            ? Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: () async {
                      final note = await controller.create();
                      if (note != null && context.mounted) {
                        widget.appState.selectNote(note.id);
                        widget.onOpenNote?.call(note);
                      }
                    },
                    icon: const Icon(Icons.add_rounded, size: 17),
                    label: const Text('新建笔记'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => showDocumentImportDialog(
                      context,
                      appState: widget.appState,
                    ),
                    icon: const Icon(Icons.upload_file_rounded, size: 17),
                    label: const Text('导入文档'),
                  ),
                ],
              )
            : null,
      );
    }

    return ListView.builder(
      // NoteCard already contributes 3px of vertical margin. Adding 5px here
      // makes the first card sit 8px below the divider, matching its 8px
      // horizontal inset instead of looking cramped against the filters.
      padding: const EdgeInsets.only(top: 5, bottom: 24),
      itemCount: controller.items.length,
      itemBuilder: (context, index) {
        final note = controller.items[index];
        final selected = controller.selected?.id == note.id;
        return NoteCard(
          note: note,
          selected: selected,
          trash: controller.filter == NoteFilter.trash,
          selectable: _selectionMode,
          checked: _checked.contains(note.id),
          onTap: () async {
            if (_selectionMode) {
              _toggleChecked(note.id);
              return;
            }
            if (controller.selected?.id == note.id) {
              await controller.deselect();
              widget.appState.selectNote(null);
              return;
            }
            await controller.select(note.id);
            widget.appState.selectNote(note.id);
            final full = controller.selected;
            if (full != null) widget.onOpenNote?.call(full);
          },
          onFavorite: () => controller.toggleFavorite(note.id),
          onPin: () => controller.togglePinned(note.id),
          onRestore: () => controller.restore(note.id),
          onDelete: () => controller.delete(note.id),
        );
      },
    );
  }
}

enum _SelectionState { none, some, all }

class _SelectionMark extends StatelessWidget {
  const _SelectionMark({required this.state});

  final _SelectionState state;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AnimatedContainer(
      duration: AppTokens.motionFast,
      width: 16,
      height: 16,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: state == _SelectionState.none
            ? Colors.transparent
            : palette.brand,
        border: Border.all(
          color: state == _SelectionState.none
              ? palette.borderStrong
              : palette.brand,
          width: 1.3,
        ),
      ),
      child: switch (state) {
        _SelectionState.none => null,
        _SelectionState.some => Container(
          width: 7,
          height: 1.6,
          decoration: BoxDecoration(
            color: palette.onBrand,
            borderRadius: BorderRadius.circular(1),
          ),
        ),
        _SelectionState.all => Icon(
          Icons.check_rounded,
          size: 12,
          color: palette.onBrand,
        ),
      },
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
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
      child: AnimatedContainer(
        duration: AppTokens.motionFast,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? palette.brandSoft : palette.sidebar,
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
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
