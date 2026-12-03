// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/agent/plugins/plugin_manager.dart';
import 'package:open_note/agent/skills/builtin_skills.dart';
import 'package:open_note/agent/skills/skill_loader.dart';
import 'package:open_note/agent/skills/skill_registry.dart';
import 'package:open_note/agent/tools/tool_registry.dart';
import 'package:open_note/core/event_bus.dart';
import 'package:open_note/core/security/secret_vault.dart';
import 'package:open_note/data/database/app_database.dart';
import 'package:open_note/data/database/extension_dao.dart';
import 'package:open_note/data/database/settings_dao.dart';
import 'package:open_note/domain/plugin.dart';
import 'package:open_note/domain/skill.dart';
import 'package:open_note/services/settings_store.dart';

void main() {
  test('plugin manifest reads permissions from a JSON array', () {
    final manifest = PluginManifest.fromJson({
      'id': 'com.example.weather',
      'name': 'Weather',
      'version': '1.0.0',
      'permissions': ['network', 'notes.read'],
    });
    expect(manifest.permissions, ['network', 'notes.read']);

    final legacy = PluginManifest.fromJson({
      'id': 'com.example.legacy',
      'name': 'Legacy',
      'version': '1.0.0',
      'permissions': 'network, shell',
    });
    expect(legacy.permissions, ['network', 'shell']);
  });

  test('plugin install registers tools and skills', () async {
    final directory = await Directory.systemTemp.createTemp('opennote_plugin_');
    final database = await AppDatabase.open(overridePath: directory.path);
    try {
      final skills = SkillRegistry(
        dao: ExtensionDao(database),
        loader: SkillLoader(),
      );
      await skills.init(database.skillsDirectory);
      final tools = ToolRegistry();
      final manager = PluginManager(
        database: database,
        dao: ExtensionDao(database),
        skills: skills,
        tools: tools,
        events: EventBus(),
        settings: SettingsStore(
          dao: SettingsDao(database),
          vault: SecretVault(directory),
        ),
      );

      final manifest = {
        'id': 'com.example.hello',
        'name': 'Hello Tools',
        'version': '1.0.0',
        'apiVersion': '1',
        'description': 'test plugin',
        'permissions': ['network'],
        'contributes': {
          'tools': [
            {
              'name': 'hello',
              'description': 'hello',
              'inputSchema': {
                'type': 'object',
                'properties': {
                  'name': {'type': 'string'},
                },
                'required': ['name'],
              },
              'kind': 'http',
              'request': {
                'method': 'GET',
                'url': 'https://example.com?name={{name}}',
              },
            },
          ],
          'skills': ['skills/demo'],
        },
      };
      final skill = '''---
name: demo
description: demo skill from plugin
version: 1.0.0
---
# Demo
Do the thing.
''';
      final archive = Archive()
        ..addFile(
          ArchiveFile(
            'plugin.json',
            utf8.encode(jsonEncode(manifest)).length,
            utf8.encode(jsonEncode(manifest)),
          ),
        )
        ..addFile(
          ArchiveFile(
            'skills/demo/SKILL.md',
            utf8.encode(skill).length,
            utf8.encode(skill),
          ),
        );
      final zip = File('${directory.path}/plugin.zip')
        ..writeAsBytesSync(ZipEncoder().encode(archive));

      await manager.installZip(zip.path);
      expect(manager.plugins, hasLength(1));
      expect(tools.get('plugin_com_example_hello_hello'), isNotNull);
      expect(
        skills.all.any((s) => s.description.contains('demo skill')),
        isTrue,
      );
      // Plugin ids may contain dots; the qualified skill name must still match
      // the skill-name grammar or the contributed skill is unusable.
      final contributed = skills.get('com-example-hello-demo');
      expect(contributed, isNotNull);
      expect(contributed!.isUsable, isTrue);

      await skills.ensureBuiltIns(BuiltinSkills.all);
      expect(skills.get('note-to-pdf')?.source, SkillSource.bundled);
      expect(skills.get('note-to-pdf')?.enabled, isTrue);
    } finally {
      await database.close();
      await directory.delete(recursive: true);
    }
  });
}
