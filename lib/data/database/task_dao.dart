// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:sqflite/sqflite.dart';

import '../../core/json.dart';
import '../../domain/task.dart';
import 'app_database.dart';

class TaskDao {
  TaskDao(this._app);

  final AppDatabase _app;
  Database get _db => _app.db;

  Future<void> upsert(TaskItem task) async {
    await _db.insert(
      'tasks',
      task.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<TaskItem?> get(String id) async {
    final rows = await _db.query(
      'tasks',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : TaskItem.fromMap(rows.first);
  }

  Future<List<TaskItem>> list({
    TaskStatus? status,
    String? linkedNoteId,
    String? query,
    int limit = 200,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (status != null) {
      where.add('status = ?');
      args.add(status.name);
    }
    if (linkedNoteId != null) {
      where.add('linked_note_id = ?');
      args.add(linkedNoteId);
    }
    if (query != null && query.trim().isNotEmpty) {
      where.add('(title LIKE ? OR detail LIKE ?)');
      final like = '%${query.trim()}%';
      args
        ..add(like)
        ..add(like);
    }
    final rows = await _db.query(
      'tasks',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy:
          "CASE priority WHEN 'high' THEN 0 WHEN 'normal' THEN 1 ELSE 2 END, due_at IS NULL, due_at ASC, created_at DESC",
      limit: limit,
    );
    return rows.map(TaskItem.fromMap).toList();
  }

  Future<List<TaskItem>> openTasks({int limit = 100}) =>
      list(status: TaskStatus.open, limit: limit);

  Future<List<TaskItem>> dueReminders(DateTime now, {int limit = 50}) async {
    final rows = await _db.query(
      'tasks',
      where:
          "status = 'open' AND ((remind_at IS NOT NULL AND remind_at <= ?) OR (remind_at IS NULL AND due_at IS NOT NULL AND due_at <= ?))",
      whereArgs: [now.millisecondsSinceEpoch, now.millisecondsSinceEpoch],
      orderBy: 'COALESCE(remind_at, due_at) ASC',
      limit: limit,
    );
    return rows.map(TaskItem.fromMap).toList();
  }

  Future<List<TaskItem>> upcoming({int limit = 20}) async {
    final rows = await _db.query(
      'tasks',
      where: "status = 'open' AND due_at IS NOT NULL AND due_at >= ?",
      whereArgs: [DateTime.now().millisecondsSinceEpoch],
      orderBy: 'due_at ASC',
      limit: limit,
    );
    return rows.map(TaskItem.fromMap).toList();
  }

  Future<void> complete(String id) async {
    await _db.update(
      'tasks',
      {
        'status': TaskStatus.done.name,
        'completed_at': DateTime.now().millisecondsSinceEpoch,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> reopen(String id) async {
    await _db.update(
      'tasks',
      {
        'status': TaskStatus.open.name,
        'completed_at': null,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> delete(String id) async {
    await _db.delete('tasks', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> countOpen() async {
    final result = await _db.rawQuery(
      "SELECT COUNT(*) AS c FROM tasks WHERE status = 'open'",
    );
    return (result.first['c'] as num?)?.toInt() ?? 0;
  }

  Future<int> countToday() async {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day);
    final end = start.add(const Duration(days: 1));
    final result = await _db.rawQuery(
      "SELECT COUNT(*) AS c FROM tasks WHERE status = 'open' AND due_at >= ? AND due_at < ?",
      [start.millisecondsSinceEpoch, end.millisecondsSinceEpoch],
    );
    return (result.first['c'] as num?)?.toInt() ?? 0;
  }

  Future<void> patch(String id, Map<String, Object?> fields) async {
    await _db.update(
      'tasks',
      {...fields, 'updated_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<bool> wasReminded(TaskItem task) =>
      Future.value(Json.asInt(task.meta['reminded_at']) != null);

  Future<void> markReminded(String id) async {
    final task = await get(id);
    if (task == null) return;
    final meta = Map<String, Object?>.from(task.meta)
      ..['reminded_at'] = DateTime.now().millisecondsSinceEpoch;
    await patch(id, {'meta': Json.encode(meta)});
  }
}
