// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../core/event_bus.dart';
import '../../core/json.dart';
import '../../core/logger.dart';
import '../../core/text_tools.dart';
import '../../data/database/app_database.dart';
import '../../data/database/extension_dao.dart';
import '../../domain/plugin.dart';
import '../../domain/skill.dart';
import '../../services/settings_store.dart';
import '../skills/skill_loader.dart';
import '../skills/skill_registry.dart';
import '../tools/tool.dart';
import '../tools/tool_registry.dart';
import 'mcp_client.dart';

/// Installs and activates declarative plugins. Arbitrary Dart code is never
/// loaded; complex integrations must run as an MCP process or HTTP service.
class PluginManager {
  PluginManager({
    required this.database,
    required this.dao,
    required this.skills,
    required this.tools,
    required this.events,
    required this.settings,
  });

  final AppDatabase database;
  final ExtensionDao dao;
  final SkillRegistry skills;
  final ToolRegistry tools;
  final EventBus events;
  final SettingsStore settings;

  final SkillLoader _skillLoader = SkillLoader();
  final Map<String, List<String>> _toolNames = {};
  final Map<String, List<McpClient>> _clients = {};
  List<InstalledPlugin> _plugins = [];

  List<InstalledPlugin> get plugins => List.unmodifiable(_plugins);

  Future<void> init() async {
    _plugins = await dao.plugins();
    for (final plugin in _plugins) {
      if (!plugin.enabled) continue;
      try {
        await _activate(plugin);
      } catch (error, stack) {
        AppLogger.instance.warn(
          'plugins',
          'Failed to activate ${plugin.manifest.id}',
          error: error,
          stackTrace: stack,
        );
      }
    }
  }

  Future<PluginManifest> installZip(String path) async {
    final bytes = await File(path).readAsBytes();
    if (bytes.length > 30 * 1024 * 1024) {
      throw const FormatException('插件包超过 30MB');
    }
    final archive = ZipDecoder().decodeBytes(bytes);
    final temp = Directory(
      p.join(
        database.pluginsDirectory.path,
        '.import_${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    await temp.create(recursive: true);
    try {
      for (final entry in archive) {
        if (!entry.isFile) continue;
        final relative = entry.name.replaceAll('\\', '/');
        if (relative.startsWith('/') || relative.contains('..')) continue;
        final file = File(p.join(temp.path, relative));
        if (!p.isWithin(temp.path, file.path)) continue;
        await file.parent.create(recursive: true);
        await file.writeAsBytes(entry.content as List<int>);
      }
      final manifestFile = _findManifest(temp);
      if (manifestFile == null) {
        throw const FormatException('压缩包中没有 plugin.json');
      }
      return await _installDirectory(manifestFile.parent);
    } finally {
      if (temp.existsSync()) await temp.delete(recursive: true);
    }
  }

  Future<PluginManifest> installFolder(String path) =>
      _installDirectory(Directory(path));

  Future<PluginManifest> _installDirectory(Directory source) async {
    final manifestFile = File(p.join(source.path, 'plugin.json'));
    if (!manifestFile.existsSync()) {
      throw const FormatException('缺少 plugin.json');
    }
    final manifest = PluginManifest.fromJson(
      Json.decodeMap(await manifestFile.readAsString()),
    );
    if (!manifest.isValid) {
      throw const FormatException('plugin.json 的 id / name / version 不合法');
    }

    final destination = Directory(
      p.join(database.pluginsDirectory.path, manifest.id),
    );
    if (destination.existsSync()) {
      await _deactivate(manifest.id);
      await destination.delete(recursive: true);
    }
    await _copyDirectory(source, destination);

    final installed = InstalledPlugin(
      manifest: manifest,
      rootPath: destination.path,
      enabled: true,
      installedAt: DateTime.now(),
    );
    await dao.upsertPlugin(installed);
    await _activate(installed);
    await _refresh();
    events.publish(
      DomainEvent(
        type: 'plugin.installed',
        payload: {'pluginId': manifest.id, 'name': manifest.name},
      ),
    );
    return manifest;
  }

  Future<void> setEnabled(String id, bool enabled) async {
    final plugin = _plugins.firstWhere((p) => p.manifest.id == id);
    await dao.setPluginEnabled(id, enabled);
    if (enabled) {
      await _activate(plugin);
    } else {
      await _deactivate(id);
    }
    await _refresh();
  }

  Future<void> uninstall(String id) async {
    await _deactivate(id);
    final directory = Directory(p.join(database.pluginsDirectory.path, id));
    if (directory.existsSync()) await directory.delete(recursive: true);
    final prefixes = _skillPrefixes(id);
    await for (final entity in database.skillsDirectory.list()) {
      if (entity is Directory &&
          prefixes.any(
            (prefix) => p.basename(entity.path).startsWith(prefix),
          )) {
        await entity.delete(recursive: true);
      }
    }
    await dao.deletePlugin(id);
    await skills.reload();
    await _refresh();
    events.publish(
      DomainEvent(type: 'plugin.removed', payload: {'pluginId': id}),
    );
  }

  Future<void> _activate(InstalledPlugin plugin) async {
    await _deactivate(plugin.manifest.id, keepSkills: true);

    final names = <String>[];
    for (final spec in plugin.manifest.tools) {
      final tool = _buildPluginTool(plugin, spec);
      tools.register(tool);
      names.add(tool.name);
    }

    final clients = <McpClient>[];
    final permissions = plugin.manifest.permissions;
    for (final spec in plugin.manifest.mcpServers) {
      if (spec.transport == McpTransport.stdio) {
        if (!permissions.contains('shell') || !settings.settings.shellEnabled) {
          AppLogger.instance.warn(
            'plugins',
            'MCP ${spec.name} needs shell permission and local command execution',
          );
          continue;
        }
      } else if (!permissions.contains('network')) {
        AppLogger.instance.warn(
          'plugins',
          'MCP ${spec.name} needs network permission',
        );
        continue;
      }
      try {
        final client = await McpClient.fromSpec(spec);
        await client.start();
        final remoteTools = await client.listTools();
        for (final remote in remoteTools) {
          final tool = _buildMcpTool(plugin, client, remote);
          tools.register(tool);
          names.add(tool.name);
        }
        clients.add(client);
      } catch (error, stack) {
        AppLogger.instance.warn(
          'plugins',
          'MCP server ${spec.name} failed',
          error: error,
          stackTrace: stack,
        );
      }
    }

    await _installSkills(plugin);
    _toolNames[plugin.manifest.id] = names;
    _clients[plugin.manifest.id] = clients;
  }

  Future<void> _deactivate(String pluginId, {bool keepSkills = false}) async {
    final names = _toolNames.remove(pluginId);
    if (names != null) tools.removeAll(names);
    final clients = _clients.remove(pluginId);
    if (clients != null) {
      for (final client in clients) {
        try {
          await client.close();
        } catch (_) {}
      }
    }
    if (!keepSkills) {
      final prefixes = _skillPrefixes(pluginId);
      await for (final entity in database.skillsDirectory.list()) {
        if (entity is Directory &&
            prefixes.any(
              (prefix) => p.basename(entity.path).startsWith(prefix),
            )) {
          await entity.delete(recursive: true);
        }
      }
      await skills.reload();
    }
  }

  Future<void> _installSkills(InstalledPlugin plugin) async {
    for (final relative in plugin.manifest.skills) {
      final directory = Directory(p.join(plugin.rootPath, relative));
      if (!directory.existsSync()) continue;
      final package = await _skillLoader.loadDirectory(
        directory,
        source: SkillSource.plugin,
      );
      if (!package.isUsable) {
        AppLogger.instance.warn(
          'plugins',
          'Invalid skill ${package.name}: ${package.error}',
        );
        continue;
      }
      final newName = _qualifiedSkillName(plugin.manifest.id, package.name);
      final destination = Directory(
        p.join(database.skillsDirectory.path, newName),
      );
      if (destination.existsSync()) await destination.delete(recursive: true);
      await _copyDirectory(directory, destination);
      final manifestFile = File(p.join(destination.path, 'SKILL.md'));
      var content = await manifestFile.readAsString();
      content = content.replaceFirst(
        RegExp(r'^name:\s*.*$', multiLine: true),
        'name: $newName',
      );
      await manifestFile.writeAsString(content);
    }
    await skills.reload();
  }

  ToolDefinition _buildPluginTool(InstalledPlugin plugin, PluginToolSpec spec) {
    final name =
        'plugin_${_sanitize(plugin.manifest.id)}_${_sanitize(spec.name)}';
    final permissions = plugin.manifest.permissions;
    return ToolDefinition(
      name: name,
      displayName: spec.name,
      description: spec.description,
      inputSchema: spec.inputSchema,
      risk: spec.kind == PluginToolKind.process
          ? ToolRisk.high
          : _risk(spec.risk),
      source: ToolSource.plugin,
      category: 'plugin',
      requiresApproval: spec.kind == PluginToolKind.process,
      timeout: Duration(seconds: spec.timeoutSeconds),
      handler: (context, args) async {
        if (spec.kind == PluginToolKind.http &&
            !permissions.contains('network')) {
          return ToolResult.error('插件未声明 network 权限，已拒绝网络请求');
        }
        if (spec.kind == PluginToolKind.process &&
            !permissions.contains('shell')) {
          return ToolResult.error('插件未声明 shell 权限，已拒绝执行命令');
        }
        try {
          return switch (spec.kind) {
            PluginToolKind.http => _runHttpTool(spec, args),
            PluginToolKind.process => _runProcessTool(spec, args),
          };
        } catch (error) {
          return ToolResult.error('插件工具执行失败：$error');
        }
      },
    );
  }

  Future<ToolResult> _runHttpTool(
    PluginToolSpec spec,
    Map<String, dynamic> args,
  ) async {
    final requestSpec = spec.request;
    final method = (requestSpec['method'] ?? 'GET').toString().toUpperCase();
    final url = _render((requestSpec['url'] ?? '').toString(), args);
    if (url.isEmpty || !url.startsWith('http')) {
      return ToolResult.error('插件工具 URL 无效');
    }
    final headers = <String, String>{};
    final rawHeaders = Json.asMap(requestSpec['headers']);
    for (final entry in rawHeaders.entries) {
      headers[entry.key] = _render(entry.value.toString(), args);
    }
    Object? body;
    final template = requestSpec['body'] ?? requestSpec['bodyTemplate'];
    if (template is Map) {
      body = _renderMap(Json.asMap(template), args);
    } else if (template is String && template.isNotEmpty) {
      final rendered = _render(template, args);
      try {
        body = jsonDecode(rendered);
      } catch (_) {
        body = rendered;
      }
    }
    final httpRequest = http.Request(method, Uri.parse(url));
    httpRequest.headers.addAll(headers);
    if (body != null) {
      httpRequest.body = body is String ? body : jsonEncode(body);
      httpRequest.headers.putIfAbsent('Content-Type', () => 'application/json');
    }
    final client = http.Client();
    http.Response response;
    try {
      final streamed = await client
          .send(httpRequest)
          .timeout(Duration(seconds: spec.timeoutSeconds));
      response = await http.Response.fromStream(streamed);
    } finally {
      client.close();
    }
    final text = utf8.decode(response.bodyBytes, allowMalformed: true);
    final ok = response.statusCode < 400;
    return ToolResult(
      ok: ok,
      content: ok
          ? TextTools.truncate(text, 8000)
          : 'HTTP ${response.statusCode}: ${TextTools.truncate(text, 2000)}',
      data: {'status': response.statusCode, 'body': text},
      error: ok ? null : 'HTTP ${response.statusCode}',
    );
  }

  Future<ToolResult> _runProcessTool(
    PluginToolSpec spec,
    Map<String, dynamic> args,
  ) async {
    if (!settings.settings.shellEnabled) {
      return ToolResult.error('本地命令执行未启用。请让用户在设置中开启。');
    }
    final command = _render((spec.request['command'] ?? '').toString(), args);
    if (command.isEmpty) return ToolResult.error('插件命令为空');
    final rawArgs = Json.asList(spec.request['args']);
    final processArgs = rawArgs
        .map((arg) => _render(arg.toString(), args))
        .toList();
    final cwd = spec.request['cwd']?.toString();
    final result = await Process.run(
      command,
      processArgs,
      workingDirectory: cwd,
      stdoutEncoding: const SystemEncoding(),
      stderrEncoding: const SystemEncoding(),
    ).timeout(Duration(seconds: spec.timeoutSeconds));
    final output = [
      if (result.stdout.toString().trim().isNotEmpty)
        result.stdout.toString().trim(),
      if (result.stderr.toString().trim().isNotEmpty)
        '[stderr] ${result.stderr.toString().trim()}',
    ].join('\n');
    return ToolResult(
      ok: result.exitCode == 0,
      content: '退出码 ${result.exitCode}\n${TextTools.truncate(output, 8000)}',
      data: {'exitCode': result.exitCode, 'output': output},
      error: result.exitCode == 0 ? null : 'exit ${result.exitCode}',
    );
  }

  ToolDefinition _buildMcpTool(
    InstalledPlugin plugin,
    McpClient client,
    McpToolInfo remote,
  ) {
    final name =
        'mcp_${_sanitize(plugin.manifest.id)}_${_sanitize(remote.name)}';
    return ToolDefinition(
      name: name,
      displayName: remote.name,
      description: remote.description.isEmpty
          ? '${plugin.manifest.name} 提供的 MCP 工具'
          : remote.description,
      inputSchema: remote.inputSchema.isEmpty
          ? const {'type': 'object', 'properties': <String, Object?>{}}
          : remote.inputSchema,
      risk: ToolRisk.medium,
      source: ToolSource.mcp,
      category: 'mcp',
      timeout: const Duration(seconds: 90),
      handler: (context, args) async {
        final result = await client.callTool(remote.name, args);
        return ToolResult(
          ok: result.ok,
          content: TextTools.truncate(result.text, 12000),
          data: {'server': plugin.manifest.name, 'tool': remote.name},
          error: result.error,
        );
      },
    );
  }

  String _render(String template, Map<String, dynamic> args) {
    var value = template;
    for (final entry in args.entries) {
      final replacement = entry.value is String
          ? entry.value as String
          : jsonEncode(entry.value);
      value = value.replaceAll('{{${entry.key}}}', replacement);
    }
    return value;
  }

  Map<String, Object?> _renderMap(
    Map<String, Object?> template,
    Map<String, dynamic> args,
  ) {
    final result = <String, Object?>{};
    for (final entry in template.entries) {
      final value = entry.value;
      if (value is String) {
        result[entry.key] = _render(value, args);
      } else if (value is Map) {
        result[entry.key] = _renderMap(Json.asMap(value), args);
      } else {
        result[entry.key] = value;
      }
    }
    return result;
  }

  ToolRisk _risk(String value) => switch (value) {
    'high' => ToolRisk.high,
    'medium' => ToolRisk.medium,
    _ => ToolRisk.low,
  };

  File? _findManifest(Directory root, {int depth = 0}) {
    final direct = File(p.join(root.path, 'plugin.json'));
    if (direct.existsSync()) return direct;
    if (depth >= 3) return null;
    for (final entity in root.listSync()) {
      if (entity is Directory) {
        final found = _findManifest(entity, depth: depth + 1);
        if (found != null) return found;
      }
    }
    return null;
  }

  Future<void> _copyDirectory(Directory source, Directory destination) async {
    await destination.create(recursive: true);
    await for (final entity in source.list(recursive: false)) {
      final name = p.basename(entity.path);
      if (entity is Directory) {
        await _copyDirectory(entity, Directory(p.join(destination.path, name)));
      } else if (entity is File) {
        await entity.copy(p.join(destination.path, name));
      }
    }
  }

  String _sanitize(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_-]'), '_');

  /// Skill names only allow lowercase letters, digits and hyphens, so the
  /// plugin id cannot be reused verbatim (ids may contain `.` and `_`).
  String _skillSlug(String pluginId) {
    var slug = pluginId
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'-+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    if (slug.isEmpty) slug = 'plugin';
    if (slug.length > 40) {
      slug =
          '${slug.substring(0, 31)}-${TextTools.sha256Hex(slug).substring(0, 8)}';
    }
    return slug;
  }

  List<String> _skillPrefixes(String pluginId) => {
    '${_skillSlug(pluginId)}-',
    // Clean up folders created by versions that used the tool-name sanitizer.
    '${_sanitize(pluginId)}-',
  }.toList();

  String _qualifiedSkillName(String pluginId, String skillName) {
    final name = '${_skillSlug(pluginId)}-$skillName';
    if (name.length <= 64) return name;
    // Keep the plugin prefix intact, shorten the contributed part and add a
    // short hash so two long names cannot collide.
    final hash = TextTools.sha256Hex(name).substring(0, 6);
    return '${name.substring(0, 57)}-$hash';
  }

  Future<void> dispose() async {
    for (final clients in _clients.values) {
      for (final client in clients) {
        try {
          await client.close();
        } catch (_) {}
      }
    }
    _clients.clear();
    _toolNames.clear();
  }

  Future<void> _refresh() async {
    _plugins = await dao.plugins();
    events.publish(DomainEvent(type: 'plugin.changed'));
  }
}
