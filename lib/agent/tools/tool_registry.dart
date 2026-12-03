// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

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

  ToolDefinition? get(String name) => _tools[name];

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
    final tool = _tools[call.name];
    if (tool == null) {
      return ToolResult.error('未知工具：${call.name}', code: 'unknown_tool');
    }
    final raw = call.arguments;
    return execute(tool, raw, context);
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
