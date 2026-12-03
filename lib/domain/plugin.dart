// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../core/json.dart';

class PluginManifest {
  const PluginManifest({
    required this.id,
    required this.name,
    required this.version,
    this.apiVersion = '1',
    this.description = '',
    this.author = '',
    this.homepage,
    this.permissions = const [],
    this.skills = const [],
    this.tools = const [],
    this.mcpServers = const [],
    this.providers = const [],
    this.themes = const [],
    this.metadata = const {},
  });

  final String id;
  final String name;
  final String version;
  final String apiVersion;
  final String description;
  final String author;
  final String? homepage;

  /// Declared capabilities: notes.read, notes.write, memory.read,
  /// memory.write, files, network, shell, calendar.
  final List<String> permissions;

  /// Relative skill directories.
  final List<String> skills;
  final List<PluginToolSpec> tools;
  final List<McpServerSpec> mcpServers;
  final List<Map<String, Object?>> providers;
  final List<Map<String, Object?>> themes;
  final Map<String, Object?> metadata;

  bool get isValid =>
      RegExp(r'^[a-z0-9][a-z0-9._-]{2,127}$').hasMatch(id) &&
      name.trim().isNotEmpty &&
      version.trim().isNotEmpty;

  List<String> get warnings {
    final issues = <String>[];
    if (!isValid) issues.add('插件 id / 名称 / 版本格式不合法');
    if (apiVersion != '1') issues.add('插件 API 版本 $apiVersion 可能不兼容');
    if (permissions.contains('shell')) issues.add('该插件要求执行本地命令');
    return issues;
  }

  factory PluginManifest.fromJson(Map<String, Object?> json) {
    final contributes = Json.asMap(json['contributes']);
    return PluginManifest(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      version: (json['version'] ?? '').toString(),
      apiVersion: (json['apiVersion'] ?? '1').toString(),
      description: (json['description'] ?? '').toString(),
      author: (json['author'] ?? '').toString(),
      homepage: json['homepage'] as String?,
      permissions: _permissionList(json['permissions']),
      skills: _stringList(contributes['skills']),
      tools: Json.asList(contributes['tools'])
          .whereType<Map>()
          .map((e) => PluginToolSpec.fromJson(Json.asMap(e)))
          .toList(),
      mcpServers: Json.asList(contributes['mcpServers'])
          .whereType<Map>()
          .map((e) => McpServerSpec.fromJson(Json.asMap(e)))
          .toList(),
      providers: Json.asList(
        contributes['providers'],
      ).whereType<Map>().map(Json.asMap).toList(),
      themes: Json.asList(
        contributes['themes'],
      ).whereType<Map>().map(Json.asMap).toList(),
      metadata: Json.asMap(json['metadata']),
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'version': version,
    'apiVersion': apiVersion,
    'description': description,
    'author': author,
    if (homepage != null) 'homepage': homepage,
    'permissions': permissions,
    'contributes': {
      'skills': skills,
      'tools': tools.map((e) => e.toJson()).toList(),
      'mcpServers': mcpServers.map((e) => e.toJson()).toList(),
      'providers': providers,
      'themes': themes,
    },
    if (metadata.isNotEmpty) 'metadata': metadata,
  };

  static List<String> _stringList(Object? value) {
    if (value is List) return value.map((e) => e.toString()).toList();
    if (value is String) return [value];
    return const [];
  }

  /// Permissions may be written as an array (the documented form), a
  /// comma-separated string, or a JSON array encoded as a string.
  static List<String> _permissionList(Object? value) {
    if (value is List) {
      return value
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    if (value is String) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return const [];
      if (trimmed.startsWith('[')) {
        final decoded = Json.decodeList(trimmed);
        if (decoded.isNotEmpty) {
          return decoded.map((e) => e.toString().trim()).toList();
        }
      }
      return trimmed
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    return const [];
  }
}

enum PluginToolKind { http, process }

class PluginToolSpec {
  const PluginToolSpec({
    required this.name,
    required this.description,
    required this.inputSchema,
    this.kind = PluginToolKind.http,
    this.request = const {},
    this.risk = 'low',
    this.timeoutSeconds = 30,
  });

  final String name;
  final String description;
  final Map<String, Object?> inputSchema;
  final PluginToolKind kind;

  /// http: {method, url, headers, bodyTemplate}
  /// process: {command, argsTemplate, cwd}
  final Map<String, Object?> request;
  final String risk;
  final int timeoutSeconds;

  Map<String, Object?> toJson() => {
    'name': name,
    'description': description,
    'inputSchema': inputSchema,
    'kind': kind.name,
    'request': request,
    'risk': risk,
    'timeoutSeconds': timeoutSeconds,
  };

  factory PluginToolSpec.fromJson(Map<String, Object?> json) => PluginToolSpec(
    name: (json['name'] ?? '').toString(),
    description: (json['description'] ?? '').toString(),
    inputSchema: Json.asMap(json['inputSchema'] ?? json['parameters']),
    kind: PluginToolKind.values.firstWhere(
      (k) => k.name == json['kind'],
      orElse: () => PluginToolKind.http,
    ),
    request: Json.asMap(json['request']),
    risk: (json['risk'] ?? 'low').toString(),
    timeoutSeconds: Json.asInt(json['timeoutSeconds']) ?? 30,
  );
}

enum McpTransport { stdio, http, sse }

class McpServerSpec {
  const McpServerSpec({
    required this.name,
    this.transport = McpTransport.stdio,
    this.command,
    this.args = const [],
    this.env = const {},
    this.url,
    this.headers = const {},
  });

  final String name;
  final McpTransport transport;
  final String? command;
  final List<String> args;
  final Map<String, String> env;
  final String? url;
  final Map<String, String> headers;

  Map<String, Object?> toJson() => {
    'name': name,
    'transport': transport.name,
    if (command != null) 'command': command,
    'args': args,
    'env': env,
    if (url != null) 'url': url,
    'headers': headers,
  };

  factory McpServerSpec.fromJson(Map<String, Object?> json) => McpServerSpec(
    name: (json['name'] ?? '').toString(),
    transport: McpTransport.values.firstWhere(
      (t) => t.name == json['transport'],
      orElse: () =>
          json['url'] != null ? McpTransport.http : McpTransport.stdio,
    ),
    command: json['command'] as String?,
    args: Json.decodeList(
      json['args'] is String ? json['args'] as String : null,
    ).cast<String>(),
    env: Json.asMap(
      json['env'],
    ).map((k, v) => MapEntry(k.toString(), v.toString())),
    url: json['url'] as String?,
    headers: Json.asMap(
      json['headers'],
    ).map((k, v) => MapEntry(k.toString(), v.toString())),
  );
}

class InstalledPlugin {
  const InstalledPlugin({
    required this.manifest,
    required this.rootPath,
    this.enabled = true,
    this.installedAt,
    this.error,
  });

  final PluginManifest manifest;
  final String rootPath;
  final bool enabled;
  final DateTime? installedAt;
  final String? error;

  InstalledPlugin copyWith({bool? enabled, String? error}) => InstalledPlugin(
    manifest: manifest,
    rootPath: rootPath,
    enabled: enabled ?? this.enabled,
    installedAt: installedAt,
    error: error ?? this.error,
  );
}
