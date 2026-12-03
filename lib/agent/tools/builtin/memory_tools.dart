// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../../../core/text_tools.dart';
import '../../../domain/memory.dart';
import '../tool.dart';
import '../tool_deps.dart';
import '../tool_schema.dart';

List<ToolDefinition> buildMemoryTools(ToolDependencies deps) {
  return [
    ToolDefinition(
      name: 'memory_recall',
      displayName: '回忆记忆',
      description: '检索与当前任务相关的长期记忆（用户偏好、事实、项目背景、经验教训）。系统已自动注入一部分，只有需要更多细节时再调用。',
      category: 'memory',
      readOnly: true,
      inputSchema: ToolSchema.object(
        {
          'query': ToolSchema.string('要回忆的主题'),
          'limit': ToolSchema.integer('条数，默认 8', minimum: 1, maximum: 30),
        },
        required: ['query'],
      ),
      handler: (context, args) async {
        final query = (args['query'] ?? '').toString();
        final limit = ((args['limit'] as num?)?.toInt() ?? 8)
            .clamp(1, 30)
            .toInt();
        final memories = await deps.memoryService.recall(query, limit: limit);
        if (memories.isEmpty) {
          return ToolResult.ok(content: '没有找到相关记忆。', data: const []);
        }
        final buffer = StringBuffer('找到 ${memories.length} 条记忆：\n');
        for (final memory in memories) {
          buffer.writeln(
            '- (${memory.layer.name}/${memory.kind.name}) ${memory.title}：${memory.content}',
          );
        }
        return ToolResult.ok(
          content: buffer.toString().trim(),
          data: memories
              .map(
                (m) => {
                  'id': m.id,
                  'layer': m.layer.name,
                  'kind': m.kind.name,
                  'title': m.title,
                  'content': m.content,
                  'confidence': m.confidence,
                },
              )
              .toList(),
        );
      },
    ),
    ToolDefinition(
      name: 'memory_remember',
      displayName: '记住信息',
      description: '写入一条长期记忆。仅用于用户明确要求记住、或稳定且未来有用的偏好/事实/经验；不要保存一次性任务状态。',
      category: 'memory',
      risk: ToolRisk.medium,
      inputSchema: ToolSchema.object(
        {
          'title': ToolSchema.string('简短标题（<=30 字）'),
          'content': ToolSchema.string('记忆内容（<=200 字）'),
          'kind': ToolSchema.string(
            '类型',
            enumValues: [
              'preference',
              'fact',
              'person',
              'project',
              'routine',
              'lesson',
              'constraint',
            ],
          ),
          'layer': ToolSchema.string(
            '层级',
            enumValues: ['semantic', 'procedural'],
          ),
          'tags': ToolSchema.stringArray('标签'),
          'confidence': ToolSchema.number('置信度 0-1，默认 0.8'),
          'importance': ToolSchema.number('重要性 0-1，默认 0.6'),
          'scope': ToolSchema.string('作用域：global 或 note:<id>'),
        },
        required: ['title', 'content'],
      ),
      handler: (context, args) async {
        final title = (args['title'] ?? '').toString().trim();
        final content = (args['content'] ?? '').toString().trim();
        if (title.isEmpty || content.isEmpty) {
          return ToolResult.error('标题和内容不能为空');
        }
        final kind = _memoryKind((args['kind'] ?? 'fact').toString());
        final layer =
            (args['layer'] ??
                        (kind == MemoryKind.lesson ? 'procedural' : 'semantic'))
                    .toString() ==
                'procedural'
            ? MemoryLayer.procedural
            : MemoryLayer.semantic;
        final saved = await deps.memoryService.remember([
          MemoryCandidate(
            layer: layer,
            kind: kind,
            title: TextTools.truncate(title, 40),
            content: TextTools.truncate(content, 240),
            tags: (args['tags'] as List?)?.cast<String>() ?? const [],
            confidence: ((args['confidence'] as num?)?.toDouble() ?? 0.8).clamp(
              0,
              1,
            ),
            importance: ((args['importance'] as num?)?.toDouble() ?? 0.6).clamp(
              0,
              1,
            ),
            scope: (args['scope'] ?? 'global').toString(),
          ),
        ], sourceConversationId: context.conversationId);
        return ToolResult.ok(
          content: saved.isEmpty
              ? '记忆未写入（可能置信度过低）。'
              : '已记住：${saved.first.title}',
          data: saved.map((m) => {'id': m.id, 'title': m.title}).toList(),
        );
      },
    ),
    ToolDefinition(
      name: 'memory_forget',
      displayName: '忘记记忆',
      description: '删除一条长期记忆。这是破坏性操作，需要用户确认。',
      category: 'memory',
      risk: ToolRisk.high,
      requiresApproval: true,
      inputSchema: ToolSchema.object(
        {'memory_id': ToolSchema.string('记忆 ID')},
        required: ['memory_id'],
      ),
      handler: (context, args) async {
        final id = (args['memory_id'] ?? '').toString();
        final memory = await deps.memories.get(id);
        if (memory == null) return ToolResult.error('记忆 $id 不存在');
        await deps.memoryService.delete(id);
        return ToolResult.ok(content: '已忘记「${memory.title}」。');
      },
    ),
    ToolDefinition(
      name: 'memory_list',
      displayName: '列出记忆',
      description: '按层级或关键词列出长期记忆，用于让用户查看/核对。',
      category: 'memory',
      readOnly: true,
      inputSchema: ToolSchema.object({
        'layer': ToolSchema.string(
          '层级',
          enumValues: ['semantic', 'episodic', 'procedural'],
        ),
        'query': ToolSchema.string('关键词'),
        'limit': ToolSchema.integer('数量，默认 30', minimum: 1, maximum: 100),
      }),
      handler: (context, args) async {
        final layer = args['layer'] == null
            ? null
            : MemoryLayer.values.firstWhere(
                (l) => l.name == args['layer'],
                orElse: () => MemoryLayer.semantic,
              );
        final limit = ((args['limit'] as num?)?.toInt() ?? 30)
            .clamp(1, 100)
            .toInt();
        final memories = await deps.memories.list(
          layer: layer,
          status: MemoryStatus.active,
          query: args['query'] as String?,
          limit: limit,
        );
        final buffer = StringBuffer('共 ${memories.length} 条记忆：\n');
        for (final memory in memories) {
          buffer.writeln('- [${memory.id}] ${memory.title}：${memory.content}');
        }
        return ToolResult.ok(
          content: buffer.toString().trim(),
          data: memories
              .map(
                (m) => {
                  'id': m.id,
                  'layer': m.layer.name,
                  'kind': m.kind.name,
                  'title': m.title,
                  'content': m.content,
                },
              )
              .toList(),
        );
      },
    ),
  ];
}

MemoryKind _memoryKind(String value) {
  try {
    return MemoryKind.values.firstWhere((k) => k.name == value);
  } catch (_) {
    return MemoryKind.fact;
  }
}
