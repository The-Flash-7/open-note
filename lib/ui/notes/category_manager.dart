// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart' hide Text;

import '../../domain/category.dart';
import '../components/app_dialog.dart';
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';
import '../components/app_toast.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';
import 'notes_controller.dart';

/// Opens the hierarchy-aware category manager.
Future<void> showCategoryManager(
  BuildContext context, {
  required NotesController notes,
}) {
  return showAppDialog<void>(
    context: context,
    title: '分类管理',
    description: '分类用来归档笔记，可以多级嵌套；删除父分类会影响它的全部子分类。',
    maxWidth: 580,
    child: _CategoryManagerBody(notes: notes),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('完成'),
      ),
    ],
  );
}

class _CategoryManagerBody extends StatelessWidget {
  const _CategoryManagerBody({required this.notes});

  final NotesController notes;

  List<NoteCategory> _ordered(List<NoteCategory> all) {
    final children = <String?, List<NoteCategory>>{};
    for (final category in all) {
      children.putIfAbsent(category.parentId, () => []).add(category);
    }
    final result = <NoteCategory>[];
    void walk(String? parent) {
      for (final category in children[parent] ?? const <NoteCategory>[]) {
        result.add(category);
        walk(category.id);
      }
    }

    walk(null);
    // Be defensive about orphaned rows from an older database.
    for (final category in all) {
      if (!result.any((item) => item.id == category.id)) result.add(category);
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AnimatedBuilder(
      animation: notes,
      builder: (context, _) {
        final categories = _ordered(notes.categories);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    categories.isEmpty ? '还没有分类' : '共 ${categories.length} 个分类',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ),
                FilledButton.icon(
                  onPressed: () => _create(context, null),
                  icon: const Icon(Icons.create_new_folder_outlined, size: 16),
                  label: const Text('新建分类'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (categories.isEmpty)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 34),
                decoration: BoxDecoration(
                  color: palette.surfaceSunken,
                  borderRadius: BorderRadius.circular(AppTokens.radiusMD),
                  border: Border.all(color: palette.border),
                ),
                child: Column(
                  children: [
                    Icon(
                      Icons.folder_open_rounded,
                      size: 30,
                      color: palette.textTertiary,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '创建第一个分类，之后可以在笔记列表按分类筛选',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: palette.textTertiary,
                      ),
                    ),
                  ],
                ),
              )
            else
              Container(
                constraints: const BoxConstraints(maxHeight: 440),
                decoration: BoxDecoration(
                  color: palette.surfaceSunken,
                  borderRadius: BorderRadius.circular(AppTokens.radiusMD),
                  border: Border.all(color: palette.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemCount: categories.length,
                  separatorBuilder: (_, _) => Divider(
                    height: 1,
                    thickness: 1,
                    color: palette.border.withValues(alpha: 0.55),
                    indent: 16,
                  ),
                  itemBuilder: (context, index) {
                    final category = categories[index];
                    return _CategoryRow(
                      category: category,
                      totalNoteCount: notes.categoryTotalNotes(category),
                      onAddChild: () => _create(context, category),
                      onRename: () => _rename(context, category),
                      onDelete: () => _delete(context, category),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }

  Future<void> _create(BuildContext context, NoteCategory? parent) async {
    final controller = TextEditingController();
    final name = await showAppDialog<String>(
      context: context,
      title: parent == null ? '新建分类' : '在「${parent.name}」下新建分类',
      description: parent == null ? null : '新分类会作为子分类归档笔记。',
      maxWidth: 380,
      child: TextField(
        controller: controller,
        autofocus: true,
        textInputAction: TextInputAction.done,
        decoration: const InputDecoration(hintText: '分类名称'),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(controller.text),
          child: const Text('创建'),
        ),
      ],
    );
    controller.dispose();
    if (name == null || !context.mounted) return;
    try {
      await notes.createCategory(name, parentId: parent?.id);
    } catch (error) {
      if (context.mounted) {
        AppToast.show(context, '$error', type: AppToastType.error);
      }
    }
  }

  Future<void> _rename(BuildContext context, NoteCategory category) async {
    final controller = TextEditingController(text: category.name);
    final name = await showAppDialog<String>(
      context: context,
      title: '重命名分类',
      maxWidth: 380,
      child: TextField(
        controller: controller,
        autofocus: true,
        textInputAction: TextInputAction.done,
        decoration: const InputDecoration(hintText: '分类名称'),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(controller.text),
          child: const Text('保存'),
        ),
      ],
    );
    controller.dispose();
    if (name == null || !context.mounted) return;
    try {
      await notes.renameCategory(category.id, name);
    } catch (error) {
      if (context.mounted) {
        AppToast.show(context, '$error', type: AppToastType.error);
      }
    }
  }

  Future<void> _delete(BuildContext context, NoteCategory category) async {
    final impact = await notes.categoryImpact(category.id);
    if (!context.mounted) return;
    final details = <String>[];
    if (impact.hasChildren) {
      details.add(context.tr('包含 ${impact.childCount} 个子分类'));
    }
    if (impact.hasNotes) {
      details.add(context.tr('共 ${impact.noteCount} 篇笔记'));
    }
    final detailText = details.isEmpty
        ? ''
        : context.isEnglish
        ? ' (${details.join(', ')})'
        : '（${details.join('，')}）';
    final subject = context.isEnglish
        ? '“${category.name}”$detailText.'
        : '「${category.name}」$detailText。';
    final message = impact.hasNotes
        ? '$subject${context.tr('子分类会一并删除。请选择如何处理其中的笔记；')}'
              '${context.tr('选择删除时笔记会先移入回收站，仍可恢复。')}'
        : '$subject${context.tr('删除后无法恢复分类，笔记本身不受影响。')}';

    CategoryDeleteStrategy? strategy;
    if (!impact.hasNotes) {
      final confirmed = await showConfirmDialog(
        context,
        title: '删除分类？',
        message: message,
        confirmLabel: '删除分类',
        destructive: true,
      );
      if (!confirmed) return;
      strategy = CategoryDeleteStrategy.releaseNotes;
    } else {
      strategy = await showAppDialog<CategoryDeleteStrategy>(
        context: context,
        title: '删除分类？',
        description: message,
        maxWidth: 460,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          Tooltip(
            message: context.tr('保留这些笔记，只删除分类；笔记会变成“未分类”，不会移入回收站。'),
            child: TextButton(
              onPressed: () => Navigator.of(
                context,
              ).pop(CategoryDeleteStrategy.releaseNotes),
              child: const Text('释放笔记分类'),
            ),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(CategoryDeleteStrategy.trashNotes),
            style: FilledButton.styleFrom(
              backgroundColor: context.palette.danger,
              foregroundColor: Colors.white,
            ),
            child: const Text('删除笔记并删分类'),
          ),
        ],
      );
    }
    if (strategy == null || !context.mounted) return;
    await notes.deleteCategory(category.id, strategy: strategy);
    if (!context.mounted) return;
    AppToast.show(
      context,
      strategy == CategoryDeleteStrategy.trashNotes
          ? '已删除分类，${impact.noteCount} 篇笔记已移入回收站'
          : '已删除分类，${impact.noteCount} 篇笔记已释放分类',
      type: AppToastType.success,
    );
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({
    required this.category,
    required this.totalNoteCount,
    required this.onAddChild,
    required this.onRename,
    required this.onDelete,
  });

  final NoteCategory category;
  final int totalNoteCount;
  final VoidCallback onAddChild;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      onTap: onRename,
      child: Padding(
        padding: EdgeInsets.fromLTRB(14 + category.level * 18, 8, 8, 8),
        child: Row(
          children: [
            Icon(
              category.level == 0
                  ? Icons.folder_rounded
                  : Icons.subdirectory_arrow_right_rounded,
              size: 16,
              color: category.level == 0
                  ? palette.brandStrong
                  : palette.textTertiary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                category.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: palette.textPrimary,
                  fontWeight: category.level == 0
                      ? FontWeight.w600
                      : FontWeight.w400,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(AppTokens.radiusFull),
                border: Border.all(color: palette.border),
              ),
              child: Text(
                '$totalNoteCount 篇',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: palette.textTertiary,
                  fontSize: 9.5,
                ),
              ),
            ),
            PopupMenuButton<String>(
              tooltip: '分类操作',
              padding: EdgeInsets.zero,
              iconSize: 17,
              icon: Icon(Icons.more_horiz_rounded, color: palette.textTertiary),
              onSelected: (value) {
                switch (value) {
                  case 'child':
                    onAddChild();
                    break;
                  case 'rename':
                    onRename();
                    break;
                  case 'delete':
                    onDelete();
                    break;
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'child', child: Text('新建子分类')),
                PopupMenuItem(value: 'rename', child: Text('重命名')),
                PopupMenuDivider(),
                PopupMenuItem(value: 'delete', child: Text('删除分类')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
