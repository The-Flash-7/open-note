// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../../../domain/category.dart';
import '../../../domain/tool_call.dart';
import '../tool.dart';
import '../tool_deps.dart';
import '../tool_schema.dart';

/// Category (folder) tools. Categories are hierarchical; note counts include
/// descendants unless a tool says otherwise.
List<ToolDefinition> buildCategoryTools(ToolDependencies deps) {
  return [
    ToolDefinition(
      name: 'category_notes',
      displayName: '列出分类下的笔记',
      description: '列出某个分类下的笔记。分类可以嵌套，默认包含全部子分类。用户说「工作分类里的笔记」时先用它，不要靠猜分类 ID。',
      category: 'notes',
      readOnly: true,
      inputSchema: ToolSchema.object({
        'category_id': ToolSchema.string('分类 ID；不知道时改用 category_name'),
        'category_name': ToolSchema.string('分类名称或路径，例如「工作」或「工作 / 项目」'),
        'include_descendants': ToolSchema.boolean('是否包含子分类，默认 true'),
        'limit': ToolSchema.integer('返回数量，默认 30', minimum: 1, maximum: 100),
      }),
      handler: (context, args) async {
        final category = await _resolve(
          deps,
          id: args['category_id'] as String?,
          name: args['category_name'] as String?,
        );
        if (category == null) {
          return ToolResult.error('没有找到该分类。请先调用 note_list_categories 查看真实分类。');
        }
        final includeDescendants = args['include_descendants'] != false;
        final ids = includeDescendants
            ? await deps.noteService.categorySubtreeIds(category.id)
            : [category.id];
        final limit = ((args['limit'] as num?)?.toInt() ?? 30)
            .clamp(1, 100)
            .toInt();
        final items = await deps.notes.list(categoryIds: ids, limit: limit);
        final buffer = StringBuffer(
          '分类「${category.name}」${includeDescendants ? '（含子分类）' : ''}'
          '共 ${items.length} 篇：\n',
        );
        for (final item in items) {
          buffer.writeln(
            '- [${item.id}] 《${item.title}》'
            '${item.tags.isEmpty ? '' : ' #${item.tags.join(' #')}'}',
          );
        }
        if (items.isEmpty) buffer.writeln('（该分类下暂时没有笔记）');
        return ToolResult.ok(
          content: buffer.toString().trim(),
          data: {
            'categoryId': category.id,
            'categoryName': category.name,
            'count': items.length,
            'notes': items
                .map(
                  (item) => {
                    'id': item.id,
                    'title': item.title,
                    'preview': item.preview,
                    'tags': item.tags,
                  },
                )
                .toList(),
          },
          meta: {'count': items.length},
        );
      },
    ),
    ToolDefinition(
      name: 'category_create',
      displayName: '创建分类',
      description:
          '新建笔记分类。可通过 parent_id 或 parent_name 放到已有分类下，形成多级分类。创建前先检查现有分类，避免重复。',
      category: 'notes',
      inputSchema: ToolSchema.object(
        {
          'name': ToolSchema.string('新分类名称'),
          'parent_id': ToolSchema.string('父分类 ID（可选）'),
          'parent_name': ToolSchema.string('父分类名称或路径（可选）'),
        },
        required: ['name'],
      ),
      handler: (context, args) async {
        final name = (args['name'] ?? '').toString().trim();
        if (name.isEmpty) return ToolResult.error('分类名称不能为空');
        final parent = await _resolve(
          deps,
          id: args['parent_id'] as String?,
          name: args['parent_name'] as String?,
        );
        if ((args['parent_id'] != null || args['parent_name'] != null) &&
            parent == null) {
          return ToolResult.error('父分类不存在，请先查看分类列表。');
        }
        try {
          final category = await deps.noteService.createCategory(
            name,
            parentId: parent?.id,
          );
          return ToolResult.ok(
            content:
                '已创建分类「${category.name}」'
                '${parent == null ? '' : '（位于「${parent.name}」下）'}，'
                'ID: ${category.id}',
            data: {
              'id': category.id,
              'name': category.name,
              'parentId': category.parentId,
            },
          );
        } on Object catch (error) {
          return ToolResult.error('$error');
        }
      },
    ),
    ToolDefinition(
      name: 'category_rename',
      displayName: '重命名分类',
      description: '修改分类名称。不能与同级分类重名。',
      category: 'notes',
      risk: ToolRisk.medium,
      inputSchema: ToolSchema.object(
        {
          'category_id': ToolSchema.string('分类 ID'),
          'category_name': ToolSchema.string('分类名称或路径（不知道 ID 时用）'),
          'new_name': ToolSchema.string('新的分类名称'),
        },
        required: ['new_name'],
      ),
      handler: (context, args) async {
        final category = await _resolve(
          deps,
          id: args['category_id'] as String?,
          name: args['category_name'] as String?,
        );
        if (category == null) return ToolResult.error('没有找到该分类。');
        final newName = (args['new_name'] ?? '').toString().trim();
        if (newName.isEmpty) return ToolResult.error('新的分类名称不能为空');
        try {
          await deps.noteService.renameCategory(category.id, newName);
          return ToolResult.ok(
            content: '已将分类「${category.name}」重命名为「$newName」。',
            data: {'id': category.id, 'name': newName},
          );
        } on Object catch (error) {
          return ToolResult.error('$error');
        }
      },
    ),
    ToolDefinition(
      name: 'note_set_category',
      displayName: '修改笔记分类',
      description:
          '把一篇笔记移动到指定分类，或传空分类名将其移到「未分类」。按名称操作前先用 note_list_categories 确认。',
      category: 'notes',
      risk: ToolRisk.medium,
      inputSchema: ToolSchema.object(
        {
          'note_id': ToolSchema.string('笔记 ID'),
          'category_id': ToolSchema.string('目标分类 ID（可选）'),
          'category_name': ToolSchema.string('目标分类名称或路径；传空字符串表示移到未分类'),
        },
        required: ['note_id'],
      ),
      handler: (context, args) async {
        final noteId = (args['note_id'] ?? '').toString();
        final note = await deps.notes.get(noteId);
        if (note == null) return ToolResult.error('笔记 $noteId 不存在或已删除');
        final rawName = args['category_name'] as String?;
        final uncategorize = rawName != null && rawName.trim().isEmpty;
        NoteCategory? category;
        if (!uncategorize) {
          category = await _resolve(
            deps,
            id: args['category_id'] as String?,
            name: rawName,
          );
          if (category == null) {
            return ToolResult.error('没有找到目标分类。请先调用 note_list_categories 查看分类。');
          }
        }
        final updated = await deps.noteService.setCategory(
          noteId,
          category?.id,
        );
        if (updated == null) return ToolResult.error('笔记 $noteId 不存在');
        return ToolResult.ok(
          content:
              '已将《${note.title}》移到'
              '${category == null ? '未分类' : '「${category.name}」'}。',
          data: {
            'noteId': noteId,
            'categoryId': category?.id,
            'categoryName': category?.name,
          },
          citations: [
            Citation(
              noteId: updated.id,
              title: updated.title,
              snippet: updated.preview,
            ),
          ],
        );
      },
    ),
    ToolDefinition(
      name: 'category_delete',
      displayName: '删除分类',
      description:
          '删除一个分类及其全部子分类。必须明确 strategy：release_notes 释放笔记分类，trash_notes 把笔记移到回收站。系统会请求用户确认。',
      category: 'notes',
      risk: ToolRisk.high,
      requiresApproval: true,
      inputSchema: ToolSchema.object(
        {
          'category_id': ToolSchema.string('分类 ID'),
          'category_name': ToolSchema.string('分类名称或路径（不知道 ID 时用）'),
          'strategy': ToolSchema.string(
            '笔记处理方式',
            enumValues: ['release_notes', 'trash_notes'],
          ),
        },
        required: ['strategy'],
      ),
      handler: (context, args) async {
        final category = await _resolve(
          deps,
          id: args['category_id'] as String?,
          name: args['category_name'] as String?,
        );
        if (category == null) return ToolResult.error('没有找到该分类。');
        final strategy = (args['strategy'] ?? '').toString() == 'trash_notes'
            ? CategoryDeleteStrategy.trashNotes
            : CategoryDeleteStrategy.releaseNotes;
        final impact = await deps.noteService.deleteCategory(
          category.id,
          strategy: strategy,
        );
        return ToolResult.ok(
          content:
              '已删除分类「${category.name}」'
              '${impact.hasChildren ? '及 ${impact.childCount} 个子分类' : ''}，'
              '${impact.noteCount} 篇笔记'
              '${strategy == CategoryDeleteStrategy.trashNotes ? '已移到回收站' : '已释放分类'}。',
          data: {
            'categoryId': category.id,
            'name': category.name,
            'noteCount': impact.noteCount,
            'strategy': strategy.name,
          },
        );
      },
    ),
  ];
}

Future<NoteCategory?> _resolve(
  ToolDependencies deps, {
  String? id,
  String? name,
}) {
  return deps.noteService.resolveCategory(id: id, name: name);
}
