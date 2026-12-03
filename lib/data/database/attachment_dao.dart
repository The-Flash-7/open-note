// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:sqflite/sqflite.dart';

import '../../domain/attachment.dart';
import 'app_database.dart';

class AttachmentDao {
  AttachmentDao(this._app);

  final AppDatabase _app;
  Database get _db => _app.db;

  Future<void> upsert(Attachment attachment) async {
    await _db.insert(
      'attachments',
      attachment.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Attachment?> get(String id) async {
    final rows = await _db.query(
      'attachments',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : Attachment.fromMap(rows.first);
  }

  Future<List<Attachment>> forNote(String noteId) async {
    final rows = await _db.query(
      'attachments',
      where: 'note_id = ?',
      whereArgs: [noteId],
      orderBy: 'created_at ASC',
    );
    return rows.map(Attachment.fromMap).toList();
  }

  Future<void> delete(String id) async {
    await _db.delete('attachments', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> deleteForNote(String noteId) async {
    await _db.delete('attachments', where: 'note_id = ?', whereArgs: [noteId]);
  }

  Future<int> countForNote(String noteId) async {
    final rows = await _db.rawQuery(
      'SELECT COUNT(*) AS c FROM attachments WHERE note_id = ?',
      [noteId],
    );
    return (rows.first['c'] as num?)?.toInt() ?? 0;
  }
}
