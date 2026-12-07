// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';

import '../../core/cancellation.dart';
import '../../core/logger.dart';
import '../../core/security/injection_guard.dart';
import '../../domain/tool_call.dart';
import '../harness/agent_types.dart';
import 'tool.dart';

class ToolRegistry {
  ToolRegistry({this.maxContentChars = 16000});

  final int maxContentChars;
  final Map<String, ToolDefinition> _tools = {};

  List<ToolDefinition> get all =>
      _tools.values.toList()..sort((a, b) => a.name.compareTo(b.name));

  int get length => _tools.length;

  void register(ToolDefinition tool) {
    if (_tools.containsKey(tool.name)) {
      AppLogger.instance.warn('tools', 'Overriding tool ${tool.name}');
    }
    _tools[tool.name] = tool;
  }

  void registerAll(Iterable<ToolDefinition> tools) {
    for (final tool in tools) {
      register(tool);
    }
  }

  void removeSource(ToolSource source) {
    _tools.removeWhere((_, tool) => tool.source == source);
  }

  void remove(String name) {
    _tools.remove(name);
  }

  void removeAll(Iterable<String> names) {
    for (final name in names) {
      _tools.remove(name);
    }
  }

  /// Natural names models reach for instead of the registered snake_case
  /// ones. Models regularly call `search_notes` when the tool is
  /// `note_search`; refusing the call just burns a turn and paints a scary
  /// "unknown tool" card, so near-misses are mapped to the real tool.
  static const Map<String, String> _aliases = {
    'search_notes': 'note_search',
    'notes_search': 'note_search',
    'find_notes': 'note_search',
    'query_notes': 'note_search',
    'list_notes': 'note_list',
    'notes_list': 'note_list',
    'read_note': 'note_read',
    'get_note': 'note_read',
    'create_note': 'note_create',
    'add_note': 'note_create',
    'new_note': 'note_create',
    'update_note': 'note_update',
    'edit_note': 'note_update',
    'append_note': 'note_append',
    'delete_note': 'note_delete',
    'list_tasks': 'task_list',
    'get_tasks': 'task_list',
    'create_task': 'task_create',
    'add_task': 'task_create',
    'create_reminder': 'task_create',
    'add_reminder': 'task_create',
    'remind_me': 'task_create',
    'complete_task': 'task_complete',
    'list_files': 'file_list',
    'read_file': 'file_read',
    'write_file': 'file_write',
    'remember': 'memory_remember',
    'recall': 'memory_recall',
    'search_memory': 'memory_recall',
    'search_web': 'web_search',
    'web_query': 'web_search',
    'fetch_url': 'web_fetch',
    'open_website': 'open_url',
    'current_datetime': 'current_time',
    'get_time': 'current_time',
    'get_current_time': 'current_time',
    'notify': 'system_notify',
  };

  /// Canonical name for [name], following [_aliases] when needed.
  String resolveName(String name) {
    final key = name.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_');
    if (_tools.containsKey(key)) return key;
    final alias = _aliases[key];
    if (alias != null && _tools.containsKey(alias)) return alias;
    return key;
  }

  ToolDefinition? get(String name) => _tools[resolveName(name)];

  /// Tools whose names are closest to an unknown one, for error messages.
  /// Keeping the list short matters: it lands in the model's context.
  List<String> similarNames(String name, {int limit = 5}) {
    final key = name.trim().toLowerCase();
    final scored = <(int, String)>[];
    for (final tool in _tools.keys) {
      scored.add((_distance(key, tool), tool));
    }
    scored.sort((a, b) => a.$1.compareTo(b.$1));
    return [
      for (final entry in scored.where((e) => e.$1 <= 4).take(limit)) entry.$2,
    ];
  }

  static int _distance(String a, String b) {
    if (a == b) return 0;
    final previous = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      var last = previous[0];
      previous[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final temp = previous[j];
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        final best = [
          previous[j] + 1,
          previous[j - 1] + 1,
          last + cost,
        ].reduce((x, y) => x < y ? x : y);
        previous[j] = best;
        last = temp;
      }
    }
    return previous[b.length];
  }

  List<ToolDefinition> resolve({
    required AgentMode mode,
    List<String> allowedTools = const [],
    Set<String> disabledTools = const {},
    bool includeDestructive = true,
  }) {
    final allowed = allowedTools.where((t) => t.trim().isNotEmpty).toList();
    return all.where((tool) {
      if (!tool.enabled || tool.hidden) return false;
      if (disabledTools.contains(tool.name)) return false;
      if (!includeDestructive && tool.isDestructive) return false;
      if (mode == AgentMode.ask && !tool.readOnly) return false;
      if (allowed.isNotEmpty && !_matchesAny(tool.name, allowed)) return false;
      return true;
    }).toList();
  }

  bool _matchesAny(String name, List<String> patterns) {
    for (final pattern in patterns) {
      if (pattern == name) return true;
      if (pattern.endsWith('*') &&
          name.startsWith(pattern.substring(0, pattern.length - 1))) {
        return true;
      }
    }
    return false;
  }

  Future<ToolResult> executeCall(ToolCall call, ToolContext context) async {
    final tool = get(call.name);
    if (tool == null) {
      return ToolResult.error(
        unknownToolMessage(call.name),
        code: 'unknown_tool',
      );
    }
    final raw = call.arguments;
    return execute(tool, raw, context);
  }

  /// The message a model (and the tool card) sees when it asked for a tool
  /// that does not exist. Naming the closest matches lets it retry correctly
  /// in the same turn instead of guessing again.
  String unknownToolMessage(String name) {
    final candidates = similarNames(name);
    if (candidates.isEmpty) return '未知工具：$name';
    return '未知工具：$name。最接近的工具：${candidates.join('、')}';
  }

  Future<ToolResult> execute(
    ToolDefinition tool,
    Map<String, dynamic> arguments,
    ToolContext context,
  ) async {
    context.cancellationToken?.throwIfCancelled();
    final validation = validate(tool, arguments);
    if (validation != null) {
      return ToolResult.error(validation, code: 'invalid_arguments');
    }
    final started = DateTime.now();
    try {
      final result = await tool
          .handler(context, arguments)
          .timeout(
            tool.timeout,
            onTimeout: () => ToolResult.error(
              '工具 ${tool.name} 执行超时（${tool.timeout.inSeconds}s）',
              code: 'timeout',
            ),
          );
      context.cancellationToken?.throwIfCancelled();
      final duration = DateTime.now().difference(started);
      return _normalise(tool, result, duration);
    } on OperationCancelledException {
      return ToolResult.error('操作已取消', code: 'cancelled');
    } on TimeoutException {
      return ToolResult.error(
        '工具 ${tool.name} 执行超时（${tool.timeout.inSeconds}s）',
        code: 'timeout',
      );
    } catch (error, stack) {
      AppLogger.instance.warn(
        'tools',
        'Tool ${tool.name} failed',
        error: error,
        stackTrace: stack,
      );
      return ToolResult.error(
        '工具 ${tool.name} 执行失败：$error',
        code: 'tool_error',
      );
    }
  }

  String? validate(ToolDefinition tool, Map<String, dynamic> args) {
    final schema = tool.inputSchema;
    final properties = schema['properties'];
    if (properties is! Map) return null;
    final required = schema['required'];
    if (required is List) {
      for (final key in required) {
        if (!args.containsKey(key) ||
            args[key] == null ||
            (args[key] is String && (args[key] as String).trim().isEmpty)) {
          return '缺少必需参数：$key';
        }
      }
    }
    for (final entry in args.entries) {
      final definition = properties[entry.key];
      if (definition is! Map) continue;
      final type = definition['type'];
      if (type is! String) continue;
      final value = entry.value;
      if (value == null) continue;
      switch (type) {
        case 'string':
          if (value is! String) args[entry.key] = value.toString();
          break;
        case 'number':
          final number = value is num
              ? value.toDouble()
              : double.tryParse(value.toString());
          if (number == null) return '参数 ${entry.key} 应为数字';
          args[entry.key] = number;
          break;
        case 'integer':
          final number = value is int
              ? value
              : value is num
              ? value.toInt()
              : int.tryParse(value.toString());
          if (number == null) return '参数 ${entry.key} 应为整数';
          args[entry.key] = number;
          break;
        case 'boolean':
          if (value is bool) break;
          final text = value.toString().toLowerCase();
          if (text == 'true' || text == '1') {
            args[entry.key] = true;
          } else if (text == 'false' || text == '0') {
            args[entry.key] = false;
          } else {
            return '参数 ${entry.key} 应为布尔值';
          }
          break;
        case 'array':
          if (value is! List) return '参数 ${entry.key} 应为数组';
          break;
        case 'object':
          if (value is! Map) return '参数 ${entry.key} 应为对象';
          break;
      }
    }
    return null;
  }

  ToolResult _normalise(
    ToolDefinition tool,
    ToolResult result,
    Duration duration,
  ) {
    var content = result.content.trim();
    final untrusted =
        result.meta['untrusted'] == true ||
        tool.category == 'web' ||
        tool.category == 'skills' ||
        tool.category == 'mcp' ||
        tool.name == 'file_read' ||
        tool.name == 'shell_run';
    InjectionScan? scan;
    if (untrusted && content.isNotEmpty) {
      scan = InjectionGuard.scan(content);
      content = InjectionGuard.annotate(content, scan);
    }
    if (content.isEmpty) {
      content = result.ok ? '（工具 ${tool.name} 已完成，无文本输出）' : '（无错误详情）';
    }
    if (content.length > maxContentChars) {
      content =
          '${content.substring(0, maxContentChars)}\n\n[输出过长，已截断 ${content.length - maxContentChars} 字符]';
    }
    return ToolResult(
      ok: result.ok,
      content: content,
      data: result.data,
      citations: result.citations,
      artifacts: result.artifacts,
      meta: {
        ...result.meta,
        if (scan != null) 'injectionRisk': scan.risk,
        if (scan != null) 'injectionFlags': scan.flags,
      },
      error: result.error,
      duration: duration,
    );
  }
}
