// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/logger.dart';
import '../../core/text_tools.dart';
import '../../data/database/extension_dao.dart';
import '../../domain/skill.dart';
import 'skill_loader.dart';

/// Discovers, installs and serves skill packages. Progressive disclosure is
/// enforced at this boundary: agents see summaries, then explicitly load the
/// body and resources.
class SkillRegistry {
  SkillRegistry({required this.dao, required this.loader});

  final ExtensionDao dao;
  final SkillLoader loader;

  Directory? _root;
  final Map<String, SkillPackage> _packages = {};
  final Set<String> _builtinNames = {};
  bool _initialized = false;

  bool get isInitialized => _initialized;
  Directory? get root => _root;
  List<SkillPackage> get all =>
      _packages.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  List<SkillPackage> get enabled =>
      all.where((pkg) => pkg.enabled && pkg.isUsable).toList();

  Future<void> init(Directory root) async {
    _root = root;
    await root.create(recursive: true);
    await reload();
    _initialized = true;
  }

  Future<void> reload() async {
    final root = _root;
    if (root == null) return;
    final packages = await loader.loadAll(root);
    final rows = await dao.skills();
    final enabledById = <String, bool>{
      for (final row in rows)
        (row['id'] ?? '').toString(): (row['enabled'] as num?)?.toInt() == 1,
    };
    _packages.clear();
    for (final pkg in packages) {
      final enabled = enabledById[pkg.name] ?? true;
      // Built-in packages are copied into the user's skills directory so they
      // can be edited, but their provenance must stay "official" across
      // reloads rather than degrading to a user skill.
      final value = pkg.copyWith(
        enabled: enabled,
        source: _builtinNames.contains(pkg.name)
            ? SkillSource.bundled
            : pkg.source,
      );
      _packages[value.name] = value;
      await dao.upsertSkill(
        id: value.name,
        name: value.name,
        description: value.description,
        version: value.manifest.version,
        source: value.source.name,
        path: value.rootPath,
        enabled: value.enabled,
        manifest: value.manifest.toJson(),
      );
    }
    // Drop DB rows whose folders disappeared.
    for (final row in rows) {
      final id = (row['id'] ?? '').toString();
      if (!_packages.containsKey(id)) {
        await dao.deleteSkill(id);
      }
    }
    AppLogger.instance.info('skills', 'Loaded ${_packages.length} skills');
  }

  SkillPackage? get(String name) => _packages[name];

  Future<SkillPackage> installZip(String path) async {
    final root = _root;
    if (root == null) throw StateError('SkillRegistry not initialized');
    final installed = await loader.installZip(File(path), root);
    if (installed == null) throw const FormatException('技能包安装失败');
    _packages[installed.name] = installed;
    await dao.upsertSkill(
      id: installed.name,
      name: installed.name,
      description: installed.description,
      version: installed.manifest.version,
      source: installed.source.name,
      path: installed.rootPath,
      enabled: true,
      manifest: installed.manifest.toJson(),
    );
    return installed;
  }

  Future<SkillPackage> create({
    required String name,
    required String description,
    required String body,
    String? whenToUse,
    List<String> allowedTools = const [],
    List<String> triggers = const [],
    List<String> tags = const [],
  }) async {
    final root = _root;
    if (root == null) throw StateError('SkillRegistry not initialized');
    final created = await loader.createSkill(
      skillsRoot: root,
      name: name,
      description: description,
      body: body,
      whenToUse: whenToUse,
      allowedTools: allowedTools,
      triggers: triggers,
      tags: tags,
    );
    _packages[created.name] = created;
    await dao.upsertSkill(
      id: created.name,
      name: created.name,
      description: created.description,
      version: created.manifest.version,
      source: created.source.name,
      path: created.rootPath,
      enabled: true,
      manifest: created.manifest.toJson(),
    );
    return created;
  }

  Future<void> toggle(String name, bool enabled) async {
    final pkg = _packages[name];
    if (pkg == null) return;
    _packages[name] = pkg.copyWith(enabled: enabled);
    await dao.setSkillEnabled(name, enabled);
  }

  Future<void> delete(String name) async {
    final pkg = _packages.remove(name);
    if (pkg != null) {
      final directory = Directory(pkg.rootPath);
      if (directory.existsSync()) await directory.delete(recursive: true);
    }
    await dao.deleteSkill(name);
  }

  String catalogPrompt({int maxSkills = 40, int maxDescription = 220}) {
    final skills = enabled.take(maxSkills).toList();
    if (skills.isEmpty) return '';
    final buffer = StringBuffer();
    for (final skill in skills) {
      final description = TextTools.truncate(skill.description, maxDescription);
      buffer.writeln('- ${skill.name}：$description');
      if (skill.manifest.whenToUse.trim().isNotEmpty) {
        buffer.writeln(
          '  适用：${TextTools.truncate(skill.manifest.whenToUse, 120)}',
        );
      }
    }
    return buffer.toString().trim();
  }

  Future<String> view(String name) async {
    final skill = _packages[name];
    if (skill == null) return '技能 $name 不存在。';
    if (!skill.enabled) return '技能 $name 已被禁用。';
    if (skill.error != null) return '技能 $name 不可用：${skill.error}';
    final buffer = StringBuffer()
      ..writeln('# ${skill.name}')
      ..writeln(skill.description)
      ..writeln()
      ..writeln(skill.body);
    if (skill.resources.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln('## 资源')
        ..writeln('使用 skill_read_resource 读取以下文件：');
      for (final resource in skill.resources.take(80)) {
        buffer.writeln(
          '- ${resource.path} (${resource.kind}, ${resource.byteSize} bytes)',
        );
      }
    }
    return buffer.toString().trim();
  }

  Future<SkillResourceReadResult> readResource(
    String name,
    String relativePath, {
    int maxBytes = 200 * 1024,
  }) async {
    final skill = _packages[name];
    if (skill == null) {
      return SkillResourceReadResult.error('技能 $name 不存在。');
    }
    final normalized = relativePath.replaceAll('\\', '/');
    if (normalized.startsWith('/') || normalized.contains('..')) {
      return SkillResourceReadResult.error('资源路径不合法。');
    }
    final file = File(p.join(skill.rootPath, normalized));
    if (!p.isWithin(skill.rootPath, file.path)) {
      return SkillResourceReadResult.error('资源路径不合法。');
    }
    if (!file.existsSync()) {
      return SkillResourceReadResult.error('资源 $normalized 不存在。');
    }
    final size = await file.length();
    if (size > maxBytes) {
      return SkillResourceReadResult.error('资源过大（$size bytes）。');
    }
    try {
      return SkillResourceReadResult.ok(await file.readAsString());
    } catch (_) {
      return SkillResourceReadResult.error('该资源不是文本文件，无法直接读取。');
    }
  }

  Future<void> ensureBuiltIns(Map<String, Map<String, String>> skills) async {
    final root = _root;
    if (root == null) return;
    _builtinNames.addAll(skills.keys);
    for (final entry in skills.entries) {
      final directory = Directory(p.join(root.path, entry.key));
      if (directory.existsSync()) continue;
      await directory.create(recursive: true);
      for (final fileEntry in entry.value.entries) {
        final file = File(p.join(directory.path, fileEntry.key));
        await file.parent.create(recursive: true);
        await file.writeAsString(fileEntry.value);
      }
    }
    await reload();
  }
}

class SkillResourceReadResult {
  const SkillResourceReadResult({required this.ok, this.content, this.error});
  final bool ok;
  final String? content;
  final String? error;

  factory SkillResourceReadResult.ok(String content) =>
      SkillResourceReadResult(ok: true, content: content);
  factory SkillResourceReadResult.error(String error) =>
      SkillResourceReadResult(ok: false, error: error);
}
