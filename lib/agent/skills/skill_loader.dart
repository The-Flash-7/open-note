// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../../core/logger.dart';
import '../../core/text_tools.dart';
import '../../domain/skill.dart';

class SkillLoader {
  SkillLoader({this.maxResourceBytes = 2 * 1024 * 1024});

  final int maxResourceBytes;

  Future<SkillPackage> loadDirectory(
    Directory directory, {
    SkillSource source = SkillSource.user,
    bool enabled = true,
  }) async {
    final manifestFile = File(p.join(directory.path, 'SKILL.md'));
    if (!manifestFile.existsSync()) {
      return SkillPackage(
        manifest: const SkillManifest(name: '', description: ''),
        rootPath: directory.path,
        body: '',
        source: source,
        enabled: enabled,
        error: '缺少 SKILL.md',
      );
    }
    final raw = await manifestFile.readAsString();
    final parsed = parseFrontmatter(raw);
    final manifest = SkillManifest.fromFrontmatter(parsed.frontmatter);
    if (!manifest.isValid) {
      return SkillPackage(
        manifest: manifest,
        rootPath: directory.path,
        body: parsed.body,
        source: source,
        enabled: enabled,
        error: 'SKILL.md frontmatter 不合法（name/description）',
      );
    }

    final resources = <SkillResource>[];
    await for (final entity in directory.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is! File) continue;
      final relative = p.relative(entity.path, from: directory.path);
      if (relative == 'SKILL.md') continue;
      if (relative.split(p.separator).contains('.git')) continue;
      final stat = await entity.stat();
      if (stat.size > maxResourceBytes) continue;
      resources.add(
        SkillResource(
          path: relative.replaceAll(p.separator, '/'),
          byteSize: stat.size,
          kind: _kind(relative),
        ),
      );
      if (resources.length >= 200) break;
    }

    return SkillPackage(
      manifest: manifest,
      rootPath: directory.path,
      body: parsed.body.trim(),
      resources: resources,
      source: source,
      enabled: enabled,
      installedAt: DateTime.now(),
      checksum: TextTools.sha256Hex(raw),
    );
  }

  Future<List<SkillPackage>> loadAll(
    Directory root, {
    SkillSource source = SkillSource.user,
  }) async {
    if (!root.existsSync()) return [];
    final packages = <SkillPackage>[];
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final pkg = await loadDirectory(entity, source: source);
      packages.add(pkg);
    }
    return packages;
  }

  ParsedSkillFile parseFrontmatter(String raw) {
    final normalised = raw.replaceAll('\r\n', '\n');
    if (!normalised.startsWith('---\n')) {
      return ParsedSkillFile(frontmatter: const {}, body: normalised);
    }
    final end = normalised.indexOf('\n---', 4);
    if (end < 0) {
      return ParsedSkillFile(frontmatter: const {}, body: normalised);
    }
    final header = normalised.substring(4, end);
    var body = normalised.substring(end + 4);
    if (body.startsWith('\n')) body = body.substring(1);
    try {
      final yaml = loadYaml(header);
      if (yaml is YamlMap) {
        return ParsedSkillFile(
          frontmatter: yaml.map((k, v) => MapEntry(k.toString(), v)),
          body: body,
        );
      }
    } catch (error) {
      AppLogger.instance.warn('skills', 'Invalid frontmatter', error: error);
    }
    return ParsedSkillFile(frontmatter: const {}, body: normalised);
  }

  Future<SkillPackage?> installZip(
    File archiveFile,
    Directory skillsRoot,
  ) async {
    final bytes = await archiveFile.readAsBytes();
    if (bytes.length > 20 * 1024 * 1024) {
      throw const FormatException('技能包超过 20MB');
    }
    final archive = ZipDecoder().decodeBytes(bytes);
    final temp = Directory(
      p.join(
        skillsRoot.path,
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

      final manifest = _findManifest(temp);
      if (manifest == null) throw const FormatException('压缩包中没有 SKILL.md');
      final root = manifest.parent;
      final parsed = await loadDirectory(root, source: SkillSource.imported);
      if (!parsed.isUsable) {
        throw FormatException(parsed.error ?? '技能包不合法');
      }
      final destination = Directory(p.join(skillsRoot.path, parsed.name));
      if (destination.existsSync()) {
        await destination.delete(recursive: true);
      }
      await _copyDirectory(root, destination);
      return await loadDirectory(destination, source: SkillSource.imported);
    } finally {
      if (temp.existsSync()) await temp.delete(recursive: true);
    }
  }

  File? _findManifest(Directory root, {int depth = 0}) {
    final direct = File(p.join(root.path, 'SKILL.md'));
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

  Future<SkillPackage> createSkill({
    required Directory skillsRoot,
    required String name,
    required String description,
    required String body,
    String? whenToUse,
    List<String> allowedTools = const [],
    List<String> triggers = const [],
    List<String> tags = const [],
  }) async {
    final directory = Directory(p.join(skillsRoot.path, name));
    if (directory.existsSync()) {
      throw FormatException('技能 $name 已存在');
    }
    await directory.create(recursive: true);
    final buffer = StringBuffer()
      ..writeln('---')
      ..writeln('name: $name')
      ..writeln('description: ${_yaml(description)}');
    if (whenToUse != null && whenToUse.isNotEmpty) {
      buffer.writeln('when_to_use: ${_yaml(whenToUse)}');
    }
    if (allowedTools.isNotEmpty) {
      buffer.writeln('allowed-tools: [${allowedTools.join(', ')}]');
    }
    if (triggers.isNotEmpty) {
      buffer.writeln('triggers: [${triggers.join(', ')}]');
    }
    if (tags.isNotEmpty) {
      buffer.writeln('tags: [${tags.map(_yaml).join(', ')}]');
    }
    buffer
      ..writeln('version: 1.0.0')
      ..writeln('---')
      ..writeln()
      ..writeln(body.trim());
    await File(
      p.join(directory.path, 'SKILL.md'),
    ).writeAsString(buffer.toString());
    return loadDirectory(directory, source: SkillSource.user);
  }

  String _yaml(String value) => jsonEncode(value);

  String _kind(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.md') || lower.endsWith('.txt')) return 'text';
    if (lower.endsWith('.json') ||
        lower.endsWith('.yaml') ||
        lower.endsWith('.yml')) {
      return 'text';
    }
    if (lower.endsWith('.py') ||
        lower.endsWith('.sh') ||
        lower.endsWith('.js') ||
        lower.endsWith('.ts')) {
      return 'script';
    }
    if (lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.svg')) {
      return 'image';
    }
    return 'file';
  }
}

class ParsedSkillFile {
  const ParsedSkillFile({required this.frontmatter, required this.body});
  final Map<String, Object?> frontmatter;
  final String body;
}
