// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:sqflite/sqflite.dart';

import '../../core/json.dart';
import 'app_database.dart';

class SettingsDao {
  SettingsDao(this._app);

  final AppDatabase _app;
  Database get _db => _app.db;

  Future<String?> get(String key) async {
    final rows = await _db.query(
      'settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> put(String key, String value) async {
    await _db.insert('settings', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> delete(String key) async {
    await _db.delete('settings', where: 'key = ?', whereArgs: [key]);
  }

  Future<Map<String, dynamic>> getJson(String key) async {
    final value = await get(key);
    return Json.decodeMap(value);
  }

  Future<void> putJson(String key, Map<String, Object?> value) async {
    await put(key, Json.encode(value));
  }

  Future<bool> getBool(String key, {bool fallback = false}) async {
    final value = await get(key);
    if (value == null) return fallback;
    return value == 'true' || value == '1';
  }
}
