// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../../../domain/task.dart';
import '../tool.dart';
import '../tool_deps.dart';
import '../tool_schema.dart';

List<ToolDefinition> buildTaskTools(ToolDependencies deps) {
  return [
    ToolDefinition(
      name: 'task_create',
      displayName: '创建待办/提醒',
      description:
          '创建一个待办事项，可带截止时间和提醒时间，并同步到系统日历/提醒（若可用）。时间使用 ISO 8601 本地时间。'
          'detail 是用户会原样看到的正文，只写这件事本身。',
      category: 'tasks',
      risk: ToolRisk.medium,
      inputSchema: ToolSchema.object(
        {
          'title': ToolSchema.string('任务标题'),
          'detail': ToolSchema.string(
            '详情，用户会原样看到；只写事项本身，不要写任务 ID、工具调用或「请勿重复创建」这类内部备注',
          ),
          'due_at': ToolSchema.string('截止时间，ISO 8601，例如 2026-12-01T18:00:00'),
          'remind_at': ToolSchema.string('提醒时间，ISO 8601'),
          'priority': ToolSchema.string(
            '优先级',
            enumValues: ['low', 'normal', 'high'],
          ),
          'note_id': ToolSchema.string('关联笔记 ID'),
          'recurrence': ToolSchema.string('重复规则，例如 FREQ=WEEKLY;BYDAY=MO'),
        },
        required: ['title'],
      ),
      handler: (context, args) async {
        final title = (args['title'] ?? '').toString().trim();
        if (title.isEmpty) return ToolResult.error('任务标题不能为空');
        final dueAt = _parseDate(args['due_at']);
        final remindAt = _parseDate(args['remind_at']);
        final task = await deps.taskService.create(
          title: title,
          detail: cleanTaskDetail(args['detail']),
          dueAt: dueAt,
          remindAt: remindAt,
          priority: _priority((args['priority'] ?? 'normal').toString()),
          source: TaskSource.agent,
          linkedNoteId: args['note_id'] as String?,
          recurrence: args['recurrence'] as String?,
        );
        return ToolResult.ok(
          content:
              '已创建任务「${task.title}」'
              '${task.dueAt == null ? '' : '，截止 ${_format(task.dueAt!)}'}'
              '${task.remindAt == null ? '' : '，提醒 ${_format(task.remindAt!)}'}。',
          data: {
            'id': task.id,
            'title': task.title,
            'dueAt': task.dueAt?.toIso8601String(),
            'remindAt': task.remindAt?.toIso8601String(),
          },
        );
      },
    ),
    ToolDefinition(
      name: 'task_list',
      displayName: '列出任务',
      description: '列出现有待办或指定状态的任务，可按关键词过滤。',
      category: 'tasks',
      readOnly: true,
      inputSchema: ToolSchema.object({
        'status': ToolSchema.string(
          '状态',
          enumValues: ['open', 'done', 'cancelled'],
        ),
        'query': ToolSchema.string('关键词'),
        'limit': ToolSchema.integer('数量，默认 30', minimum: 1, maximum: 100),
      }),
      handler: (context, args) async {
        final status = args['status'] == null
            ? TaskStatus.open
            : TaskStatus.values.firstWhere(
                (s) => s.name == args['status'],
                orElse: () => TaskStatus.open,
              );
        final limit = ((args['limit'] as num?)?.toInt() ?? 30)
            .clamp(1, 100)
            .toInt();
        final tasks = await deps.tasks.list(
          status: status,
          query: args['query'] as String?,
          limit: limit,
        );
        final buffer = StringBuffer('共 ${tasks.length} 个任务：\n');
        for (final task in tasks) {
          buffer.writeln(
            '- [${task.id}] ${task.title}'
            '${task.dueAt == null ? '' : ' · 截止 ${_format(task.dueAt!)}'}'
            '${task.status == TaskStatus.done ? ' · 已完成' : ''}',
          );
        }
        return ToolResult.ok(
          content: buffer.toString().trim(),
          data: tasks
              .map(
                (t) => {
                  'id': t.id,
                  'title': t.title,
                  'status': t.status.name,
                  'dueAt': t.dueAt?.toIso8601String(),
                  'priority': t.priority.name,
                  'linkedNoteId': t.linkedNoteId,
                },
              )
              .toList(),
        );
      },
    ),
    ToolDefinition(
      name: 'task_complete',
      displayName: '完成任务',
      description: '把任务标记为完成。',
      category: 'tasks',
      inputSchema: ToolSchema.object(
        {'task_id': ToolSchema.string('任务 ID')},
        required: ['task_id'],
      ),
      handler: (context, args) async {
        final id = (args['task_id'] ?? '').toString();
        final task = await deps.tasks.get(id);
        if (task == null) return ToolResult.error('任务 $id 不存在');
        await deps.taskService.complete(id);
        return ToolResult.ok(content: '已完成任务「${task.title}」。');
      },
    ),
    ToolDefinition(
      name: 'task_reschedule',
      displayName: '调整任务时间',
      description: '修改任务的截止时间或提醒时间。',
      category: 'tasks',
      inputSchema: ToolSchema.object(
        {
          'task_id': ToolSchema.string('任务 ID'),
          'due_at': ToolSchema.string('新的截止时间 ISO 8601'),
          'remind_at': ToolSchema.string('新的提醒时间 ISO 8601'),
        },
        required: ['task_id'],
      ),
      handler: (context, args) async {
        final id = (args['task_id'] ?? '').toString();
        final task = await deps.tasks.get(id);
        if (task == null) return ToolResult.error('任务 $id 不存在');
        final dueAt = _parseDate(args['due_at']) ?? task.dueAt;
        final remindAt = _parseDate(args['remind_at']);
        await deps.taskService.reschedule(id, dueAt, remindAt: remindAt);
        return ToolResult.ok(
          content:
              '已调整任务「${task.title}」的时间'
              '${dueAt == null ? '' : '：${_format(dueAt)}'}。',
        );
      },
    ),
    ToolDefinition(
      name: 'task_delete',
      displayName: '删除任务',
      description: '删除一个任务。破坏性操作，需要用户确认。',
      category: 'tasks',
      risk: ToolRisk.high,
      requiresApproval: true,
      inputSchema: ToolSchema.object(
        {'task_id': ToolSchema.string('任务 ID')},
        required: ['task_id'],
      ),
      handler: (context, args) async {
        final id = (args['task_id'] ?? '').toString();
        final task = await deps.tasks.get(id);
        if (task == null) return ToolResult.error('任务 $id 不存在');
        await deps.taskService.delete(id);
        return ToolResult.ok(content: '已删除任务「${task.title}」。');
      },
    ),
    ToolDefinition(
      name: 'calendar_create',
      displayName: '创建日历事件',
      description: '在系统日历中创建事件（若平台支持），同时记录到任务中心。需要标题、开始时间；结束时间可选。',
      category: 'tasks',
      risk: ToolRisk.medium,
      inputSchema: ToolSchema.object(
        {
          'title': ToolSchema.string('事件标题'),
          'start': ToolSchema.string('开始时间 ISO 8601'),
          'end': ToolSchema.string('结束时间 ISO 8601'),
          'notes': ToolSchema.string('备注'),
          'location': ToolSchema.string('地点'),
        },
        required: ['title', 'start'],
      ),
      handler: (context, args) async {
        final start = _parseDate(args['start']);
        if (start == null) return ToolResult.error('开始时间格式不合法');
        final result = await deps.system.scheduleEvent(
          title: (args['title'] ?? '').toString(),
          notes: args['notes'] as String?,
          start: start,
          end: _parseDate(args['end']),
          location: args['location'] as String?,
        );
        return ToolResult.ok(
          content: result.ok
              ? '已创建日历事件。${result.message ?? ''}'
              : '系统日历不可用：${result.message ?? '未知原因'}',
          data: {
            'provider': result.provider,
            'externalId': result.externalId,
            'fallbackPath': result.fallbackPath,
          },
        );
      },
    ),
  ];
}

DateTime? _parseDate(Object? value) {
  if (value == null) return null;
  final text = value.toString().trim();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text);
}

TaskPriority _priority(String value) => switch (value) {
  'high' => TaskPriority.high,
  'low' => TaskPriority.low,
  _ => TaskPriority.normal,
};

String _format(DateTime value) {
  final local = value.toLocal();
  return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')} '
      '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}

/// Removes the agent's own bookkeeping from a task description.
///
/// Models like to append "（任务 ID …）" or "注意：…请勿重复创建" after the
/// actual detail. Those notes are useful while the model reasons and useless
/// (or confusing) to the person reading the task, so the tool drops them
/// before they are stored. Ordinary prose is left untouched.
String? cleanTaskDetail(Object? raw) {
  if (raw == null) return null;
  var text = raw.toString();
  text = text.replaceAll(
    RegExp(
      r'[（(]\s*任务\s*ID\s*[:：]?\s*[0-9A-Za-z-]{4,}\s*[）)]',
      caseSensitive: false,
    ),
    '',
  );
  text = text.replaceAll(
    RegExp(r'(注意|备注)\s*[:：][^。！？\n]*?(任务\s*ID|请勿重复|已创建|不必重复)[^。！？\n]*[。！？]?'),
    '',
  );
  text = text
      .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
      .replaceAll(RegExp(r'。{2,}'), '。')
      .trim();
  return text.isEmpty ? null : text;
}
