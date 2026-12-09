// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../../core/json.dart';
import '../../domain/chunk.dart';
import '../../domain/memory.dart';
import 'app_database.dart';

class MemoryDao {
  MemoryDao(this._app);

  final AppDatabase _app;
  Database get _db => _app.db;

  Future<void> upsert(Memory memory) async {
    await _db.insert(
      'memories',
      memory.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Memory?> get(String id) async {
    final rows = await _db.query(
      'memories',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : Memory.fromMap(rows.first);
  }

  Future<List<Memory>> list({
    MemoryLayer? layer,
    MemoryStatus? status,
    String? scope,
    String? query,
    int limit = 200,
    int offset = 0,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (layer != null) {
      where.add('layer = ?');
      args.add(layer.name);
    }
    if (status != null) {
      where.add('status = ?');
      args.add(status.name);
    }
    if (scope != null) {
      where.add('scope = ?');
      args.add(scope);
    }
    if (query != null && query.trim().isNotEmpty) {
      where.add('(title LIKE ? OR content LIKE ? OR tags LIKE ?)');
      final like = '%${query.trim()}%';
      args
        ..add(like)
        ..add(like)
        ..add(like);
    }
    final rows = await _db.query(
      'memories',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'importance DESC, updated_at DESC',
      limit: limit,
      offset: offset,
    );
    return rows.map(Memory.fromMap).toList();
  }

  Future<List<Memory>> active({
    Iterable<MemoryLayer>? layers,
    String? scope,
    int limit = 50,
  }) async {
    final where = <String>["status = 'active'"];
    final args = <Object?>[];
    if (layers != null && layers.isNotEmpty) {
      where.add('layer IN (${List.filled(layers.length, '?').join(',')})');
      args.addAll(layers.map((l) => l.name));
    }
    if (scope != null) {
      where.add('(scope = ? OR scope = \'global\')');
      args.add(scope);
    }
    final rows = await _db.query(
      'memories',
      where: where.join(' AND '),
      whereArgs: args,
      orderBy: 'importance DESC, confidence DESC, updated_at DESC',
      limit: limit,
    );
    return rows.map(Memory.fromMap).toList();
  }

  Future<List<Memory>> search(String query, {int limit = 20}) async {
    final terms = query
        .trim()
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 2)
        .take(6)
        .toList();
    if (terms.isEmpty) return [];
    final clauses = <String>[];
    final args = <Object?>[];
    for (final term in terms) {
      clauses.add('(title LIKE ? OR content LIKE ? OR tags LIKE ?)');
      final like = '%$term%';
      args
        ..add(like)
        ..add(like)
        ..add(like);
    }
    final rows = await _db.query(
      'memories',
      where: "status = 'active' AND (${clauses.join(' OR ')})",
      whereArgs: args,
      orderBy: 'importance DESC, updated_at DESC',
      limit: limit,
    );
    return rows.map(Memory.fromMap).toList();
  }

  Future<void> touch(Iterable<String> ids) async {
    if (ids.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final placeholders = List.filled(ids.length, '?').join(',');
    await _db.rawUpdate(
      'UPDATE memories SET access_count = access_count + 1, last_accessed_at = ? WHERE id IN ($placeholders)',
      [now, ...ids],
    );
  }

  Future<void> updateFields(String id, Map<String, Object?> fields) async {
    await _db.update(
      'memories',
      {...fields, 'updated_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> delete(String id) async {
    await _db.delete('memories', where: 'id = ?', whereArgs: [id]);
    await deleteVectors([id]);
  }

  Future<void> clear() async {
    await _db.delete('memories');
    await clearVectors();
  }

  /// Stores the embedding used for semantic dedup. Kept in its own table so
  /// `query('memories')` (the per-turn recall path) never decodes blobs.
  Future<void> saveVector(String id, List<double> vector, String model) async {
    final bytes = EmbeddingBlob.encode(vector);
    if (bytes == null) return;
    await _db.insert('memory_vectors', {
      'memory_id': id,
      'model': model,
      'dim': vector.length,
      'vector': bytes,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<Map<String, List<double>>> vectors() async {
    final rows = await _db.query('memory_vectors');
    final result = <String, List<double>>{};
    for (final row in rows) {
      final bytes = row['vector'];
      if (bytes is! Uint8List || bytes.isEmpty) continue;
      try {
        result[(row['memory_id'] ?? '').toString()] = EmbeddingBlob.decode(
          bytes,
        );
      } catch (_) {
        // A corrupt row only costs one re-embed.
      }
    }
    return result;
  }

  Future<void> deleteVector(String id) => deleteVectors([id]);

  Future<void> deleteVectors(Iterable<String> ids) async {
    final list = ids.toList();
    if (list.isEmpty) return;
    await _db.delete(
      'memory_vectors',
      where: 'memory_id IN (${List.filled(list.length, '?').join(',')})',
      whereArgs: list,
    );
  }

  Future<void> clearVectors() async {
    await _db.delete('memory_vectors');
  }

  Future<int> count({MemoryStatus? status}) async {
    final result = await _db.rawQuery(
      status == null
          ? 'SELECT COUNT(*) AS c FROM memories'
          : 'SELECT COUNT(*) AS c FROM memories WHERE status = ?',
      status == null ? null : [status.name],
    );
    return (result.first['c'] as num?)?.toInt() ?? 0;
  }

  Future<void> expire(DateTime before) async {
    await _db.rawUpdate(
      "UPDATE memories SET status = 'expired' WHERE expires_at IS NOT NULL AND expires_at < ? AND status = 'active'",
      [before.millisecondsSinceEpoch],
    );
  }

  Future<List<Memory>> recentEpisodes({int limit = 20}) async {
    final rows = await _db.query(
      'memories',
      where: "layer = 'episodic' AND status = 'active'",
      orderBy: 'created_at DESC',
      limit: limit,
    );
    return rows.map(Memory.fromMap).toList();
  }

  Future<Map<String, int>> stats() async {
    final rows = await _db.rawQuery(
      'SELECT layer, COUNT(*) AS c FROM memories WHERE status = \'active\' GROUP BY layer',
    );
    return {
      for (final row in rows)
        (row['layer'] ?? '').toString(): Json.asInt(row['c']) ?? 0,
    };
  }
}
