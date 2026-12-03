// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../core/json.dart';
import '../../core/app_info.dart';
import '../../core/logger.dart';
import '../../domain/plugin.dart';

class McpToolInfo {
  const McpToolInfo({
    required this.name,
    required this.description,
    required this.inputSchema,
  });

  final String name;
  final String description;
  final Map<String, Object?> inputSchema;
}

class McpCallResult {
  const McpCallResult({required this.ok, required this.text, this.error});
  final bool ok;
  final String text;
  final String? error;
}

abstract class McpClient {
  String get name;
  Future<void> start();
  Future<List<McpToolInfo>> listTools();
  Future<McpCallResult> callTool(String tool, Map<String, Object?> arguments);
  Future<void> close();

  static Future<McpClient> fromSpec(McpServerSpec spec) async {
    return switch (spec.transport) {
      McpTransport.stdio => StdioMcpClient(spec),
      _ => HttpMcpClient(spec),
    };
  }
}

class StdioMcpClient implements McpClient {
  StdioMcpClient(this.spec);

  final McpServerSpec spec;
  Process? _process;
  int _nextId = 1;
  final Map<int, Completer<Map<String, dynamic>>> _pending = {};
  bool _started = false;

  @override
  String get name => spec.name;

  @override
  Future<void> start() async {
    if (_started) return;
    final command = spec.command;
    if (command == null || command.isEmpty) {
      throw StateError('MCP stdio server ${spec.name} 缺少 command');
    }
    _process = await Process.start(
      command,
      spec.args,
      environment: {...Platform.environment, ...spec.env},
    );
    _process!.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_onLine);
    _process!.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (line.trim().isNotEmpty) {
            AppLogger.instance.debug('mcp:${spec.name}', line);
          }
        });
    _process!.exitCode.then((code) {
      AppLogger.instance.warn('mcp:${spec.name}', 'Server exited with $code');
      for (final pending in _pending.values) {
        if (!pending.isCompleted) {
          pending.completeError(StateError('MCP server exited ($code)'));
        }
      }
      _pending.clear();
    });
    await _request('initialize', {
      'protocolVersion': '2025-06-18',
      'capabilities': <String, Object?>{},
      'clientInfo': {'name': 'OpenNote', 'version': AppInfo.version},
    });
    await _notify('notifications/initialized', {});
    _started = true;
  }

  void _onLine(String line) {
    if (line.trim().isEmpty) return;
    try {
      final json = Json.asMap(jsonDecode(line));
      final id = Json.asInt(json['id']);
      if (id != null) {
        final completer = _pending.remove(id);
        if (completer != null && !completer.isCompleted) {
          completer.complete(json);
        }
      }
    } catch (error) {
      AppLogger.instance.debug('mcp:${spec.name}', 'Non-JSON output: $line');
    }
  }

  Future<void> _send(Map<String, Object?> payload) async {
    final process = _process;
    if (process == null) throw StateError('MCP client not started');
    process.stdin.writeln(jsonEncode(payload));
    await process.stdin.flush();
  }

  Future<Map<String, dynamic>> _request(
    String method,
    Map<String, Object?> params,
  ) async {
    final id = _nextId++;
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    await _send({
      'jsonrpc': '2.0',
      'id': id,
      'method': method,
      'params': params,
    });
    final response = await completer.future.timeout(
      const Duration(seconds: 30),
    );
    final error = response['error'];
    if (error != null) {
      throw StateError(
        'MCP $method 失败：${Json.asMap(error)['message'] ?? error}',
      );
    }
    return Json.asMap(response['result']);
  }

  Future<void> _notify(String method, Map<String, Object?> params) async {
    await _send({'jsonrpc': '2.0', 'method': method, 'params': params});
  }

  @override
  Future<List<McpToolInfo>> listTools() async {
    await start();
    final result = await _request('tools/list', {});
    final tools = Json.asList(result['tools']);
    return tools
        .whereType<Map>()
        .map((raw) {
          final map = Json.asMap(raw);
          return McpToolInfo(
            name: (map['name'] ?? '').toString(),
            description: (map['description'] ?? '').toString(),
            inputSchema: Json.asMap(map['inputSchema'] ?? map['input_schema']),
          );
        })
        .where((tool) => tool.name.isNotEmpty)
        .toList();
  }

  @override
  Future<McpCallResult> callTool(
    String tool,
    Map<String, Object?> arguments,
  ) async {
    await start();
    try {
      final result = await _request('tools/call', {
        'name': tool,
        'arguments': arguments,
      });
      final content = Json.asList(result['content']);
      final text = content
          .whereType<Map>()
          .map((item) => Json.asMap(item))
          .map(
            (item) => item['type'] == 'text'
                ? (item['text'] ?? '').toString()
                : jsonEncode(item),
          )
          .join('\n');
      final isError = result['isError'] == true;
      return McpCallResult(
        ok: !isError,
        text: text.isEmpty ? 'MCP 工具已完成' : text,
        error: isError ? text : null,
      );
    } catch (error) {
      return McpCallResult(ok: false, text: '$error', error: '$error');
    }
  }

  @override
  Future<void> close() async {
    await _process?.kill();
    _process = null;
    _started = false;
  }
}

class HttpMcpClient implements McpClient {
  HttpMcpClient(this.spec);

  final McpServerSpec spec;
  String? _sessionId;
  int _nextId = 1;
  bool _started = false;

  @override
  String get name => spec.name;

  @override
  Future<void> start() async {
    if (_started) return;
    final url = spec.url;
    if (url == null || url.isEmpty) {
      throw StateError('MCP HTTP server ${spec.name} 缺少 url');
    }
    await _request('initialize', {
      'protocolVersion': '2025-06-18',
      'capabilities': <String, Object?>{},
      'clientInfo': {'name': 'OpenNote', 'version': AppInfo.version},
    });
    _started = true;
  }

  Future<Map<String, dynamic>> _request(
    String method,
    Map<String, Object?> params,
  ) async {
    final url = spec.url!;
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json, text/event-stream',
      ...spec.headers,
      if (_sessionId != null) 'Mcp-Session-Id': _sessionId!,
    };
    final response = await http
        .post(
          Uri.parse(url),
          headers: headers,
          body: jsonEncode({
            'jsonrpc': '2.0',
            'id': _nextId++,
            'method': method,
            'params': params,
          }),
        )
        .timeout(const Duration(seconds: 30));
    final session = response.headers['mcp-session-id'];
    if (session != null) _sessionId = session;
    if (response.statusCode >= 400) {
      throw StateError('MCP HTTP ${response.statusCode}');
    }
    final body = utf8.decode(response.bodyBytes).trim();
    if (body.isEmpty) return const {};
    if (body.startsWith('{')) {
      final json = Json.asMap(jsonDecode(body));
      final error = json['error'];
      if (error != null) throw StateError('${Json.asMap(error)['message']}');
      return Json.asMap(json['result']);
    }
    // SSE response: take the last data line containing a result.
    for (final line in body.split('\n').reversed) {
      if (!line.startsWith('data:')) continue;
      final data = line.substring(5).trim();
      if (data.isEmpty || data == '[DONE]') continue;
      try {
        final json = Json.asMap(jsonDecode(data));
        if (json['result'] != null) return Json.asMap(json['result']);
      } catch (_) {}
    }
    return const {};
  }

  @override
  Future<List<McpToolInfo>> listTools() async {
    await start();
    final result = await _request('tools/list', {});
    return Json.asList(result['tools'])
        .whereType<Map>()
        .map((raw) {
          final map = Json.asMap(raw);
          return McpToolInfo(
            name: (map['name'] ?? '').toString(),
            description: (map['description'] ?? '').toString(),
            inputSchema: Json.asMap(map['inputSchema'] ?? map['input_schema']),
          );
        })
        .where((tool) => tool.name.isNotEmpty)
        .toList();
  }

  @override
  Future<McpCallResult> callTool(
    String tool,
    Map<String, Object?> arguments,
  ) async {
    await start();
    try {
      final result = await _request('tools/call', {
        'name': tool,
        'arguments': arguments,
      });
      final text = Json.asList(result['content'])
          .whereType<Map>()
          .map((item) => Json.asMap(item))
          .map(
            (item) => item['type'] == 'text'
                ? (item['text'] ?? '').toString()
                : jsonEncode(item),
          )
          .join('\n');
      final isError = result['isError'] == true;
      return McpCallResult(
        ok: !isError,
        text: text.isEmpty ? 'MCP 工具已完成' : text,
        error: isError ? text : null,
      );
    } catch (error) {
      return McpCallResult(ok: false, text: '$error', error: '$error');
    }
  }

  @override
  Future<void> close() async {}
}
