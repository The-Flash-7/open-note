// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../core/json.dart';

enum SkillSource { bundled, user, plugin, imported }

/// Stable tag names the app writes itself. Free-form tags sit next to these.
class SkillTags {
  /// Stamped on every skill the agent creates from a conversation, so a
  /// user-made skill and an agent-made one are easy to tell apart.
  static const agentCreated = 'Agent 创建';
}

class SkillManifest {
  const SkillManifest({
    required this.name,
    required this.description,
    this.version = '1.0.0',
    this.license,
    this.author,
    this.whenToUse = '',
    this.allowedTools = const [],
    this.model,
    this.triggers = const [],
    this.tags = const [],
    this.inputs = const [],
    this.metadata = const {},
  });

  /// Lowercase letters, digits and hyphens; max 64 chars.
  final String name;
  final String description;
  final String version;
  final String? license;
  final String? author;
  final String whenToUse;
  final List<String> allowedTools;

  /// Optional model preference (e.g. a fast model for this workflow).
  final String? model;
  final List<String> triggers;

  /// Free-form labels for filtering the skill center. Optional: older packages
  /// and most built-ins do not declare any.
  final List<String> tags;

  /// Declarative inputs shown when the user runs the skill directly.
  final List<SkillInput> inputs;
  final Map<String, Object?> metadata;

  bool get isValid =>
      RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$').hasMatch(name) &&
      description.trim().isNotEmpty &&
      description.length <= 1024;

  factory SkillManifest.fromFrontmatter(Map<String, Object?> data) {
    return SkillManifest(
      name: (data['name'] ?? '').toString().trim(),
      description: (data['description'] ?? '').toString().trim(),
      version: (data['version'] ?? '1.0.0').toString(),
      license: data['license']?.toString(),
      author: data['author']?.toString(),
      whenToUse: (data['when_to_use'] ?? data['whenToUse'] ?? '').toString(),
      allowedTools: _stringList(
        data['allowed_tools'] ?? data['allowedTools'] ?? data['allowed-tools'],
      ),
      model: data['model']?.toString(),
      triggers: _stringList(data['triggers']),
      tags: _tags(data['tags'] ?? data['tag']),
      inputs: _inputs(data['inputs']),
      metadata: Json.asMap(data['metadata']),
    );
  }

  Map<String, Object?> toJson() => {
    'name': name,
    'description': description,
    'version': version,
    if (license != null) 'license': license,
    if (author != null) 'author': author,
    'when_to_use': whenToUse,
    'allowed_tools': allowedTools,
    if (model != null) 'model': model,
    'triggers': triggers,
    if (tags.isNotEmpty) 'tags': tags,
    'inputs': inputs.map((e) => e.toJson()).toList(),
    if (metadata.isNotEmpty) 'metadata': metadata,
  };

  static List<String> _stringList(Object? value) {
    if (value is List) return value.map((e) => e.toString()).toList();
    if (value is String && value.trim().isNotEmpty) {
      return value.split(',').map((e) => e.trim()).toList();
    }
    return const [];
  }

  /// Tags accept a YAML list, a single string or a string separated by any of
  /// the commas a Chinese keyboard produces.
  static List<String> _tags(Object? value) {
    final raw = _stringList(value);
    final seen = <String>{};
    final result = <String>[];
    for (final item in raw) {
      for (final part in item.split(RegExp(r'[,，、]'))) {
        final tag = part.trim();
        if (tag.isEmpty || tag.length > 32) continue;
        if (seen.add(tag)) result.add(tag);
      }
    }
    return result;
  }

  static List<SkillInput> _inputs(Object? value) {
    if (value is! List) return const [];
    return value
        .whereType<Map>()
        .map((e) => SkillInput.fromJson(Json.asMap(e)))
        .toList();
  }
}

class SkillInput {
  const SkillInput({
    required this.name,
    this.label,
    this.description = '',
    this.required = false,
    this.type = 'string',
    this.defaultValue,
    this.placeholder,
  });

  final String name;
  final String? label;
  final String description;
  final bool required;
  final String type;
  final Object? defaultValue;
  final String? placeholder;

  Map<String, Object?> toJson() => {
    'name': name,
    if (label != null) 'label': label,
    'description': description,
    'required': required,
    'type': type,
    if (defaultValue != null) 'default': defaultValue,
    if (placeholder != null) 'placeholder': placeholder,
  };

  factory SkillInput.fromJson(Map<String, Object?> json) => SkillInput(
    name: (json['name'] ?? '').toString(),
    label: json['label'] as String?,
    description: (json['description'] ?? '').toString(),
    required: Json.asBool(json['required']),
    type: (json['type'] ?? 'string').toString(),
    defaultValue: json['default'],
    placeholder: json['placeholder'] as String?,
  );
}

class SkillResource {
  const SkillResource({
    required this.path,
    required this.byteSize,
    this.kind = 'text',
  });

  /// Path relative to the skill root, e.g. `references/style-guide.md`.
  final String path;
  final int byteSize;
  final String kind;

  bool get isText =>
      kind == 'text' ||
      path.endsWith('.md') ||
      path.endsWith('.txt') ||
      path.endsWith('.yaml') ||
      path.endsWith('.yml') ||
      path.endsWith('.json') ||
      path.endsWith('.csv');

  /// Scripts are kept as normal skill resources and can be executed by the
  /// `skill_run_script` tool after explicit approval.
  bool get isScript =>
      kind == 'script' ||
      path.endsWith('.py') ||
      path.endsWith('.sh') ||
      path.endsWith('.js') ||
      path.endsWith('.ts');
}

class SkillPackage {
  const SkillPackage({
    required this.manifest,
    required this.rootPath,
    required this.body,
    this.resources = const [],
    this.source = SkillSource.user,
    this.enabled = true,
    this.installedAt,
    this.checksum,
    this.error,
  });

  final SkillManifest manifest;
  final String rootPath;

  /// The SKILL.md body without frontmatter.
  final String body;
  final List<SkillResource> resources;
  final SkillSource source;
  final bool enabled;
  final DateTime? installedAt;
  final String? checksum;
  final String? error;

  String get name => manifest.name;
  String get description => manifest.description;
  bool get isUsable => error == null && manifest.isValid;

  SkillPackage copyWith({
    SkillManifest? manifest,
    String? rootPath,
    String? body,
    List<SkillResource>? resources,
    SkillSource? source,
    bool? enabled,
    DateTime? installedAt,
    String? checksum,
    Object? error = _unset,
  }) {
    return SkillPackage(
      manifest: manifest ?? this.manifest,
      rootPath: rootPath ?? this.rootPath,
      body: body ?? this.body,
      resources: resources ?? this.resources,
      source: source ?? this.source,
      enabled: enabled ?? this.enabled,
      installedAt: installedAt ?? this.installedAt,
      checksum: checksum ?? this.checksum,
      error: error == _unset ? this.error : error as String?,
    );
  }
}

class SkillSummary {
  const SkillSummary({
    required this.name,
    required this.description,
    this.whenToUse = '',
    this.source = SkillSource.user,
    this.enabled = true,
    this.version = '1.0.0',
    this.tags = const [],
  });

  final String name;
  final String description;
  final String whenToUse;
  final SkillSource source;
  final bool enabled;
  final String version;
  final List<String> tags;

  factory SkillSummary.fromPackage(SkillPackage pkg) => SkillSummary(
    name: pkg.name,
    description: pkg.description,
    whenToUse: pkg.manifest.whenToUse,
    source: pkg.source,
    enabled: pkg.enabled,
    version: pkg.manifest.version,
    tags: pkg.manifest.tags,
  );
}

const _unset = Object();
