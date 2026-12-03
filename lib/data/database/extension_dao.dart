// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:sqflite/sqflite.dart';

import '../../core/json.dart';
import '../../domain/plugin.dart';
import 'app_database.dart';

class ExtensionDao {
  ExtensionDao(this._app);

  final AppDatabase _app;
  Database get _db => _app.db;

  Future<void> upsertSkill({
    required String id,
    required String name,
    required String description,
    required String version,
    required String source,
    required String path,
    required bool enabled,
    required Map<String, Object?> manifest,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.insert('skills', {
      'id': id,
      'name': name,
      'description': description,
      'version': version,
      'source': source,
      'path': path,
      'enabled': enabled ? 1 : 0,
      'manifest': Json.encode(manifest),
      'installed_at': now,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> setSkillEnabled(String id, bool enabled) async {
    await _db.update(
      'skills',
      {
        'enabled': enabled ? 1 : 0,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteSkill(String id) async {
    await _db.delete('skills', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Map<String, Object?>>> skills() async {
    return _db.query('skills', orderBy: 'installed_at DESC');
  }

  Future<void> upsertPlugin(InstalledPlugin plugin) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.insert('plugins', {
      'id': plugin.manifest.id,
      'name': plugin.manifest.name,
      'version': plugin.manifest.version,
      'path': plugin.rootPath,
      'enabled': plugin.enabled ? 1 : 0,
      'manifest': Json.encode(plugin.manifest.toJson()),
      'installed_at': now,
      'updated_at': now,
      'error': plugin.error,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> setPluginEnabled(String id, bool enabled) async {
    await _db.update(
      'plugins',
      {
        'enabled': enabled ? 1 : 0,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deletePlugin(String id) async {
    await _db.delete('plugins', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<InstalledPlugin>> plugins() async {
    final rows = await _db.query('plugins', orderBy: 'installed_at DESC');
    return rows.map((row) {
      final manifest = PluginManifest.fromJson(
        Json.decodeMap(row['manifest'] as String?),
      );
      return InstalledPlugin(
        manifest: manifest,
        rootPath: (row['path'] ?? '').toString(),
        enabled: Json.asInt(row['enabled']) == 1,
        installedAt: row['installed_at'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                (row['installed_at'] as num).toInt(),
              ),
        error: row['error'] as String?,
      );
    }).toList();
  }
}
