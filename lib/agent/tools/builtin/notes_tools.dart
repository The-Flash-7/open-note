// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:convert';
import 'dart:io';

import 'package:markdown/markdown.dart' as md;
import 'package:path/path.dart' as p;

import '../../../core/text_tools.dart';
import '../../../domain/attachment.dart';
import '../../../domain/note.dart';
import '../../../domain/tool_call.dart';
import '../tool.dart';
import '../tool_deps.dart';
import '../tool_schema.dart';

List<ToolDefinition> buildNoteTools(ToolDependencies deps) {
  return [
    ToolDefinition(
      name: 'note_search',
      displayName: '搜索笔记',
      description:
          '混合搜索笔记（关键词 + 语义 + 标签/分类过滤）。返回笔记 ID、标题、摘要与相关片段。需要了解用户笔记内容时先用它。',
      category: 'notes',
      readOnly: true,
      inputSchema: ToolSchema.object(
        {
          'query': ToolSchema.string('搜索词，支持自然语言或关键词'),
          'limit': ToolSchema.integer('返回数量，默认 10', minimum: 1, maximum: 30),
          'category_id': ToolSchema.string('按分类 ID 过滤（可选）'),
          'tags': ToolSchema.stringArray('按标签过滤（可选）'),
          'favorites_only': ToolSchema.boolean('只搜索收藏笔记'),
          'semantic': ToolSchema.boolean('是否启用语义检索，默认 true'),
        },
        required: ['query'],
      ),
      handler: (context, args) async {
        final query = (args['query'] ?? '').toString().trim();
        if (query.isEmpty) return ToolResult.error('搜索词不能为空');
        final limit = ((args['limit'] as num?)?.toInt() ?? 10)
            .clamp(1, 30)
            .toInt();
        final tags =
            (args['tags'] as List?)?.cast<String>() ?? const <String>[];
        final favoritesOnly = args['favorites_only'] == true;
        final semantic = args['semantic'] != false;

        final summaries = await deps.notes.list(
          query: query,
          categoryId: args['category_id'] as String?,
          favoritesOnly: favoritesOnly,
          limit: limit,
        );
        final matched = <String, NoteSummary>{
          for (final item in summaries) item.id: item,
        };
        final citations = <Citation>[];
        if (semantic) {
          try {
            final retrieved = await deps.retriever.retrieve(
              query,
              topK: limit,
              excludeNoteIds: matched.keys.toSet(),
            );
            for (final chunk in retrieved) {
              final note = await deps.notes.get(chunk.chunk.noteId);
              if (note == null) continue;
              if (favoritesOnly && !note.isFavorite) continue;
              if (tags.isNotEmpty && !tags.every(note.tags.contains)) continue;
              matched.putIfAbsent(note.id, () => NoteSummary.fromNote(note));
              citations.add(chunk.citation);
              if (matched.length >= limit) break;
            }
          } catch (_) {
            // Keyword results are enough when embeddings are unavailable.
          }
        }

        final results = matched.values.toList();
        if (results.isEmpty) {
          return ToolResult.ok(
            content: '没有找到与「$query」相关的笔记。',
            data: const [],
            meta: {'query': query, 'count': 0},
          );
        }
        final buffer = StringBuffer('找到 ${results.length} 篇相关笔记：\n');
        for (final note in results) {
          buffer.writeln(
            '- [${note.id}] 《${note.title}》'
            '${note.categoryId == null ? '' : ' 分类:${note.categoryId}'}'
            '${note.tags.isEmpty ? '' : ' 标签:${note.tags.join('、')}'}',
          );
          final preview = note.summary?.trim().isNotEmpty == true
              ? note.summary!
              : note.preview;
          if (preview.trim().isNotEmpty) {
            buffer.writeln('  ${TextTools.truncate(preview.trim(), 160)}');
          }
        }
        if (citations.isNotEmpty) {
          buffer.writeln('\n相关片段：');
          for (var i = 0; i < citations.length && i < 5; i++) {
            // 问答 has one turn-wide [S#] namespace managed by the harness;
            // a tool-local S1 would collide with the automatic evidence.
            final label = context.mode == 'ask' ? '片段 ${i + 1}' : '[S${i + 1}]';
            buffer.writeln(
              '$label ${TextTools.truncate(citations[i].snippet, 180)}',
            );
          }
        }
        return ToolResult.ok(
          content: buffer.toString().trim(),
          data: results
              .map(
                (note) => {
                  'id': note.id,
                  'title': note.title,
                  'preview': note.preview,
                  'tags': note.tags,
                  'categoryId': note.categoryId,
                  'isFavorite': note.isFavorite,
                  'updatedAt': note.updatedAt?.toIso8601String(),
                },
              )
              .toList(),
          citations: citations,
          meta: {'query': query, 'count': results.length},
        );
      },
    ),
    ToolDefinition(
      name: 'note_read',
      displayName: '读取笔记',
      description: '读取一篇笔记的完整内容（支持分页，避免一次塞满上下文）。返回内容、格式、标签、附件与元数据。',
      category: 'notes',
      readOnly: true,
      inputSchema: ToolSchema.object(
        {
          'note_id': ToolSchema.string('笔记 ID'),
          'offset': ToolSchema.integer('从第几个字符开始，默认 0', minimum: 0),
          'max_chars': ToolSchema.integer(
            '本次最多返回多少字符，默认 8000，最大 20000',
            minimum: 500,
            maximum: 20000,
          ),
        },
        required: ['note_id'],
      ),
      handler: (context, args) async {
        final id = (args['note_id'] ?? '').toString();
        final note = await deps.notes.get(id);
        if (note == null) return ToolResult.error('笔记 $id 不存在或已删除');
        final offset = ((args['offset'] as num?)?.toInt() ?? 0)
            .clamp(0, note.content.length)
            .toInt();
        final maxChars = ((args['max_chars'] as num?)?.toInt() ?? 8000)
            .clamp(500, 20000)
            .toInt();
        final end = (offset + maxChars).clamp(0, note.content.length).toInt();
        final slice = note.content.substring(offset, end);
        final attachments = await deps.attachments.forNote(id);
        final buffer = StringBuffer()
          ..writeln('《${note.title}》')
          ..writeln('ID: ${note.id}')
          ..writeln(
            '格式: ${note.format.name} · 字符 ${note.content.length} · 更新时间 ${_formatDate(note.updatedAt)}',
          );
        if (note.categoryId != null)
          buffer.writeln('分类 ID: ${note.categoryId}');
        if (note.tags.isNotEmpty) buffer.writeln('标签: ${note.tags.join('、')}');
        if (note.sourceUrl != null) buffer.writeln('来源: ${note.sourceUrl}');
        if (attachments.isNotEmpty) {
          buffer.writeln('附件:');
          for (final attachment in attachments) {
            buffer.writeln(
              '- ${attachment.id} ${attachment.fileName ?? ''} (${attachment.kind.name})',
            );
          }
        }
        buffer
          ..writeln('--- 内容 ---')
          ..writeln(slice);
        if (end < note.content.length) {
          buffer.writeln('\n[内容未结束，继续读取请传 offset=$end]');
        }
        return ToolResult.ok(
          content: buffer.toString(),
          data: {
            'id': note.id,
            'title': note.title,
            'format': note.format.name,
            'offset': offset,
            'nextOffset': end < note.content.length ? end : null,
            'content': slice,
            'tags': note.tags,
            'categoryId': note.categoryId,
            'attachments': attachments
                .map(
                  (a) => {
                    'id': a.id,
                    'kind': a.kind.name,
                    'fileName': a.fileName,
                  },
                )
                .toList(),
          },
          citations: [
            Citation(
              noteId: note.id,
              title: note.title,
              snippet: TextTools.truncate(slice, 220),
            ),
          ],
        );
      },
    ),
    ToolDefinition(
      name: 'note_export_pdf',
      displayName: '导出笔记为 PDF',
      description:
          '把一篇笔记导出为排版好的 PDF，保存到用户的导出目录（默认是「下载」，可在设置里改）并返回绝对路径。适合用户要求“导出 PDF / 打印 / 发给别人”时使用。',
      category: 'notes',
      risk: ToolRisk.medium,
      inputSchema: ToolSchema.object(
        {
          'note_id': ToolSchema.string('要导出的笔记 ID'),
          'file_name': ToolSchema.string('可选的文件名（不含扩展名）'),
        },
        required: ['note_id'],
      ),
      handler: (context, args) async {
        final id = (args['note_id'] ?? '').toString();
        final note = await deps.notes.get(id);
        if (note == null) return ToolResult.error('笔记 $id 不存在或已删除');
        try {
          final html = await _buildNotePdfHtml(deps, note);
          final path = await deps.system.exportPdf(
            html: html,
            suggestedName: (args['file_name'] ?? '').toString().trim().isEmpty
                ? note.title
                : (args['file_name'] ?? '').toString().trim(),
          );
          if (path == null) {
            return ToolResult.error('PDF 导出不可用：当前平台尚未提供导出桥，或文件写入失败。');
          }
          return ToolResult.ok(
            content: '已导出 PDF：$path',
            data: {'path': path, 'title': note.title},
            artifacts: [
              Artifact(
                id: path,
                kind: 'pdf',
                title: '${note.title}.pdf',
                mimeType: 'application/pdf',
                path: path,
              ),
            ],
          );
        } catch (error) {
          return ToolResult.error('导出 PDF 失败：$error');
        }
      },
    ),
    ToolDefinition(
      name: 'note_create',
      displayName: '创建笔记',
      description: '创建一篇新笔记。标题可选（不传则从内容首行生成）。内容必须与 format 匹配；默认 Markdown。',
      category: 'notes',
      inputSchema: ToolSchema.object(
        {
          'title': ToolSchema.string('标题，可选'),
          'content': ToolSchema.string('笔记内容'),
          'format': ToolSchema.string(
            '格式',
            enumValues: ['markdown', 'plainText', 'code'],
          ),
          'category_id': ToolSchema.string('分类 ID，可选'),
          'tags': ToolSchema.stringArray('标签列表'),
        },
        required: ['content'],
      ),
      handler: (context, args) async {
        final content = (args['content'] ?? '').toString();
        if (content.trim().isEmpty) return ToolResult.error('笔记内容不能为空');
        final note = await deps.noteService.create(
          title: args['title'] as String?,
          content: content,
          format: _format(args['format'] as String?),
          categoryId: args['category_id'] as String?,
          tags: (args['tags'] as List?)?.cast<String>() ?? const [],
          sourceType: NoteSourceType.ai,
        );
        return ToolResult.ok(
          content: '已创建笔记《${note.title}》，ID: ${note.id}',
          data: {'id': note.id, 'title': note.title},
          citations: [
            Citation(noteId: note.id, title: note.title, snippet: note.preview),
          ],
        );
      },
    ),
    ToolDefinition(
      name: 'note_update',
      displayName: '更新笔记',
      description: '修改笔记的标题、正文、分类或标签。正文是整体替换；只想追加内容请用 note_append。',
      category: 'notes',
      risk: ToolRisk.medium,
      inputSchema: ToolSchema.object(
        {
          'note_id': ToolSchema.string('笔记 ID'),
          'title': ToolSchema.string('新标题'),
          'content': ToolSchema.string('新的完整正文'),
          'category_id': ToolSchema.string('分类 ID'),
          'tags': ToolSchema.stringArray('新的标签列表'),
        },
        required: ['note_id'],
      ),
      handler: (context, args) async {
        final id = (args['note_id'] ?? '').toString();
        final note = await deps.notes.get(id);
        if (note == null) return ToolResult.error('笔记 $id 不存在或已删除');
        final hasChange =
            args.containsKey('title') ||
            args.containsKey('content') ||
            args.containsKey('category_id') ||
            args.containsKey('tags');
        if (!hasChange) return ToolResult.error('没有提供要修改的字段');
        final updated = note.copyWith(
          title: args['title'] as String?,
          content: args['content'] as String?,
          categoryId: args.containsKey('category_id')
              ? args['category_id'] as String?
              : note.categoryId,
          tags: (args['tags'] as List?)?.cast<String>(),
        );
        final saved = await deps.noteService.update(updated);
        return ToolResult.ok(
          content: '已更新笔记《${saved.title}》（${saved.content.length} 字符）',
          data: {'id': saved.id, 'title': saved.title},
          citations: [
            Citation(
              noteId: saved.id,
              title: saved.title,
              snippet: saved.preview,
            ),
          ],
        );
      },
    ),
    ToolDefinition(
      name: 'note_append',
      displayName: '追加内容',
      description: '在笔记末尾追加 Markdown 内容，适合记录新进展、会议补充、待办清单等。',
      category: 'notes',
      risk: ToolRisk.medium,
      inputSchema: ToolSchema.object(
        {
          'note_id': ToolSchema.string('笔记 ID'),
          'content': ToolSchema.string('要追加的内容'),
        },
        required: ['note_id', 'content'],
      ),
      handler: (context, args) async {
        final id = (args['note_id'] ?? '').toString();
        final content = (args['content'] ?? '').toString();
        if (content.trim().isEmpty) return ToolResult.error('追加内容不能为空');
        final updated = await deps.noteService.append(id, content);
        if (updated == null) return ToolResult.error('笔记 $id 不存在或已删除');
        return ToolResult.ok(
          content: '已向《${updated.title}》追加 ${content.length} 字符。',
          data: {'id': updated.id, 'title': updated.title},
        );
      },
    ),
    ToolDefinition(
      name: 'note_delete',
      displayName: '删除笔记',
      description: '把笔记移入回收站（软删除）。这是破坏性操作，系统会请求用户确认。',
      category: 'notes',
      risk: ToolRisk.high,
      requiresApproval: true,
      inputSchema: ToolSchema.object(
        {'note_id': ToolSchema.string('要删除的笔记 ID')},
        required: ['note_id'],
      ),
      handler: (context, args) async {
        final id = (args['note_id'] ?? '').toString();
        final note = await deps.notes.get(id);
        if (note == null) return ToolResult.error('笔记 $id 不存在或已删除');
        await deps.noteService.softDelete(id);
        return ToolResult.ok(
          content: '已将《${note.title}》移入回收站。',
          data: {'id': id, 'title': note.title},
        );
      },
    ),
    ToolDefinition(
      name: 'note_restore',
      displayName: '恢复笔记',
      description: '从回收站恢复一篇笔记。',
      category: 'notes',
      inputSchema: ToolSchema.object(
        {'note_id': ToolSchema.string('笔记 ID')},
        required: ['note_id'],
      ),
      handler: (context, args) async {
        final id = (args['note_id'] ?? '').toString();
        final note = await deps.notes.get(id, includeDeleted: true);
        if (note == null) return ToolResult.error('笔记 $id 不存在');
        await deps.noteService.restore(id);
        return ToolResult.ok(
          content: '已恢复《${note.title}》。',
          data: {'id': id, 'title': note.title},
        );
      },
    ),
    ToolDefinition(
      name: 'note_list',
      displayName: '列出笔记',
      description: '列出最近/收藏/指定分类或标签下的笔记，用于浏览与定位。',
      category: 'notes',
      readOnly: true,
      inputSchema: ToolSchema.object({
        'category_id': ToolSchema.string('分类 ID'),
        'tag': ToolSchema.string('标签'),
        'favorites_only': ToolSchema.boolean('只列收藏'),
        'limit': ToolSchema.integer('数量，默认 20', minimum: 1, maximum: 100),
      }),
      handler: (context, args) async {
        final limit = ((args['limit'] as num?)?.toInt() ?? 20)
            .clamp(1, 100)
            .toInt();
        final items = await deps.notes.list(
          categoryId: args['category_id'] as String?,
          tag: args['tag'] as String?,
          favoritesOnly: args['favorites_only'] == true,
          limit: limit,
        );
        final buffer = StringBuffer('共 ${items.length} 篇：\n');
        for (final item in items) {
          buffer.writeln(
            '- [${item.id}] 《${item.title}》'
            '${item.isFavorite ? ' ★' : ''}'
            '${item.tags.isEmpty ? '' : ' #${item.tags.join(' #')}'}',
          );
        }
        return ToolResult.ok(
          content: buffer.toString().trim(),
          data: items
              .map(
                (n) => {
                  'id': n.id,
                  'title': n.title,
                  'preview': n.preview,
                  'tags': n.tags,
                  'isFavorite': n.isFavorite,
                  'updatedAt': n.updatedAt?.toIso8601String(),
                },
              )
              .toList(),
          meta: {'count': items.length},
        );
      },
    ),
    ToolDefinition(
      name: 'note_list_categories',
      displayName: '列出分类',
      description:
          '列出所有分类及其层级路径和直接笔记数量。分类是层级文件夹；'
          '需要找某分类（含子分类）下的笔记时继续用 category_notes。',
      category: 'notes',
      readOnly: true,
      inputSchema: ToolSchema.emptyObject(),
      handler: (context, args) async {
        final categories = await deps.noteService.categories();
        final buffer = StringBuffer('共 ${categories.length} 个分类：\n');
        for (final category in categories) {
          final path = deps.noteService.categoryPath(category, categories);
          buffer.writeln(
            '- [${category.id}] $path'
            '${category.noteCount == 0 ? '' : '（直接包含 ${category.noteCount} 篇）'}',
          );
        }
        return ToolResult.ok(
          content: buffer.toString().trim(),
          data: categories
              .map(
                (c) => {
                  'id': c.id,
                  'name': c.name,
                  'path': deps.noteService.categoryPath(c, categories),
                  'parentId': c.parentId,
                  'level': c.level,
                  'noteCount': c.noteCount,
                },
              )
              .toList(),
        );
      },
    ),
    ToolDefinition(
      name: 'note_list_tags',
      displayName: '列出标签',
      description: '列出所有标签及其使用次数。',
      category: 'notes',
      readOnly: true,
      inputSchema: ToolSchema.emptyObject(),
      handler: (context, args) async {
        final tags = await deps.notes.tags();
        final buffer = StringBuffer('共 ${tags.length} 个标签：\n');
        for (final tag in tags) {
          buffer.writeln('- ${tag.name}（${tag.usageCount} 次）');
        }
        return ToolResult.ok(
          content: buffer.toString().trim(),
          data: tags
              .map((t) => {'name': t.name, 'usageCount': t.usageCount})
              .toList(),
        );
      },
    ),
    ToolDefinition(
      name: 'note_related_context',
      displayName: '检索相关片段',
      description: '只检索与问题相关的笔记片段（带引用编号），适合回答具体问题或做资料汇总。不会返回整篇笔记。',
      category: 'notes',
      readOnly: true,
      inputSchema: ToolSchema.object(
        {
          'query': ToolSchema.string('检索问题或关键词'),
          'top_k': ToolSchema.integer('片段数量，默认 8', minimum: 1, maximum: 20),
        },
        required: ['query'],
      ),
      handler: (context, args) async {
        final query = (args['query'] ?? '').toString().trim();
        if (query.isEmpty) return ToolResult.error('检索问题不能为空');
        final topK = ((args['top_k'] as num?)?.toInt() ?? 8)
            .clamp(1, 20)
            .toInt();
        final results = await deps.retriever.retrieve(query, topK: topK);
        if (results.isEmpty) {
          return ToolResult.ok(content: '没有检索到相关片段。', data: const []);
        }
        final buffer = StringBuffer();
        final citations = <Citation>[];
        for (var i = 0; i < results.length; i++) {
          final item = results[i];
          citations.add(item.citation);
          // The harness appends the global source index in 问答; keep the
          // tool-local label out of that mode so the two cannot disagree.
          final label = context.mode == 'ask' ? '片段 ${i + 1}' : '[S${i + 1}]';
          buffer.writeln(
            '$label 《${item.noteTitle}》${item.chunk.heading?.isNotEmpty == true ? ' · ${item.chunk.heading}' : ''}',
          );
          // The first few hits get their surrounding section; the tail keeps
          // the bare chunk so a 20-hit tool call cannot flood the context.
          final text = i < 3 ? item.context : item.chunk.content;
          buffer.writeln(TextTools.truncate(text, 1600).trim());
          buffer.writeln();
        }
        return ToolResult.ok(
          content: buffer.toString().trim(),
          data: results
              .map(
                (r) => {
                  'noteId': r.chunk.noteId,
                  'chunkId': r.chunk.id,
                  'title': r.noteTitle,
                  'heading': r.chunk.heading,
                  'snippet': TextTools.truncate(r.chunk.content, 600),
                  'score': r.score,
                },
              )
              .toList(),
          citations: citations,
        );
      },
    ),
  ];
}

NoteFormat _format(String? value) => switch (value) {
  'plainText' => NoteFormat.plainText,
  'code' => NoteFormat.code,
  _ => NoteFormat.markdown,
};

String _formatDate(DateTime? value) {
  if (value == null) return '未知';
  final local = value.toLocal();
  return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')} '
      '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}

Future<String> _buildNotePdfHtml(ToolDependencies deps, Note note) async {
  var source = note.content;
  if (note.format == NoteFormat.markdown) {
    // WebKit cannot resolve the app's attachment:// scheme. Inline local images
    // as data URLs so the PDF is self-contained and works without network.
    final references = RegExp(
      r'attachment://([A-Za-z0-9-]+)',
    ).allMatches(source).map((match) => match.group(1)!).toSet();
    for (final id in references) {
      final attachment = await deps.attachments.get(id);
      if (attachment == null) continue;
      final file = File(attachment.path);
      if (!file.existsSync()) continue;
      final size = await file.length();
      if (size > 12 * 1024 * 1024) continue;
      final bytes = await file.readAsBytes();
      final mime = attachment.mimeType ?? _pdfMimeType(attachment.path);
      source = source.replaceAll(
        'attachment://$id',
        'data:$mime;base64,${base64Encode(bytes)}',
      );
    }
  }

  final body = note.format == NoteFormat.markdown
      ? md.markdownToHtml(source, extensionSet: md.ExtensionSet.gitHubFlavored)
      : '<pre class="plain">${const HtmlEscape().convert(source)}</pre>';
  final title = const HtmlEscape().convert(note.title);
  final meta = [
    _formatDate(note.updatedAt),
    if (note.tags.isNotEmpty) note.tags.map((tag) => '#$tag').join(' '),
  ].where((item) => item.trim().isNotEmpty).join(' · ');

  return '''
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<style>
  * { box-sizing: border-box; }
  html, body { margin: 0; padding: 0; }
  body {
    padding: 0 54px;
    color: #263244;
    font-family: "PingFang SC", "Noto Sans SC", "Helvetica Neue", sans-serif;
    font-size: 11.5pt;
    line-height: 1.75;
    -webkit-print-color-adjust: exact;
  }
  .note-title {
    margin: 0 0 4pt;
    color: #111827;
    font-size: 23pt;
    font-weight: 700;
    line-height: 1.3;
  }
  .note-meta {
    margin-bottom: 20pt;
    padding-bottom: 10pt;
    border-bottom: 1px solid #DCE3EA;
    color: #7A8796;
    font-size: 9.5pt;
  }
  h1, h2, h3, h4, h5, h6 {
    color: #111827;
    font-weight: 650;
    line-height: 1.4;
    break-after: avoid;
  }
  h1 { margin: 22pt 0 8pt; font-size: 19pt; }
  h2 { margin: 19pt 0 7pt; font-size: 16pt; }
  h3 { margin: 16pt 0 6pt; font-size: 13.5pt; }
  h4, h5, h6 { margin: 13pt 0 5pt; font-size: 12pt; }
  p { margin: 7pt 0; }
  a { color: #0F766E; text-decoration: underline; }
  strong { color: #111827; font-weight: 650; }
  ul, ol { margin: 7pt 0; padding-left: 20pt; }
  li { margin: 3pt 0; }
  blockquote {
    margin: 10pt 0;
    padding: 8pt 12pt;
    border-left: 3pt solid #10B981;
    background: #F3F7F5;
    color: #4B5563;
    break-inside: avoid;
  }
  code {
    padding: 1pt 4pt;
    border-radius: 3pt;
    background: #F2F5F7;
    color: #0F766E;
    font-family: "SFMono-Regular", Menlo, monospace;
    font-size: 9.6pt;
  }
  pre {
    margin: 9pt 0;
    padding: 10pt 12pt;
    border: 1px solid #E2E8F0;
    border-radius: 5pt;
    background: #F7F9FB;
    white-space: pre-wrap;
    word-break: break-word;
    break-inside: avoid;
  }
  pre code { padding: 0; background: transparent; color: #334155; }
  pre.plain { font-size: 10.5pt; line-height: 1.7; }
  table {
    width: 100%;
    margin: 10pt 0;
    border-collapse: collapse;
    font-size: 10pt;
    break-inside: avoid;
  }
  th, td { padding: 6pt 8pt; border: 1px solid #DDE4EA; text-align: left; }
  th { background: #F3F6F8; color: #111827; font-weight: 600; }
  img { max-width: 100%; height: auto; break-inside: avoid; }
  hr { margin: 16pt 0; border: 0; border-top: 1px solid #DDE4EA; }
</style>
</head>
<body>
  <div class="note-title">$title</div>
  <div class="note-meta">$meta</div>
  $body
</body>
</html>
''';
}

String _pdfMimeType(String path) {
  return switch (p.extension(path).toLowerCase()) {
    '.jpg' || '.jpeg' => 'image/jpeg',
    '.gif' => 'image/gif',
    '.webp' => 'image/webp',
    '.svg' => 'image/svg+xml',
    '.bmp' => 'image/bmp',
    _ => 'image/png',
  };
}
