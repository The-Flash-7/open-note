// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:sqflite/sqflite.dart';

import '../../core/text_tools.dart';
import '../../domain/chunk.dart';
import 'app_database.dart';

class ChunkDao {
  ChunkDao(this._app);

  final AppDatabase _app;
  Database get _db => _app.db;

  bool get ftsAvailable => _app.ftsAvailable;

  Future<void> replaceForNote(String noteId, List<NoteChunk> chunks) async {
    await _db.transaction((txn) async {
      await txn.delete(
        'note_chunks',
        where: 'note_id = ?',
        whereArgs: [noteId],
      );
      if (ftsAvailable) {
        await txn.delete(
          'note_chunks_fts',
          where: 'note_id = ?',
          whereArgs: [noteId],
        );
      }
      for (final chunk in chunks) {
        await txn.insert(
          'note_chunks',
          chunk.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        if (ftsAvailable && chunk.ftsText != null) {
          await txn.insert('note_chunks_fts', {
            'chunk_id': chunk.id,
            'note_id': chunk.noteId,
            'fts_text': chunk.ftsText,
          });
        }
      }
    });
  }

  Future<void> deleteForNote(String noteId) async {
    await _db.transaction((txn) async {
      await txn.delete(
        'note_chunks',
        where: 'note_id = ?',
        whereArgs: [noteId],
      );
      if (ftsAvailable) {
        await txn.delete(
          'note_chunks_fts',
          where: 'note_id = ?',
          whereArgs: [noteId],
        );
      }
    });
  }

  Future<List<NoteChunk>> byNote(String noteId) async {
    final rows = await _db.query(
      'note_chunks',
      where: 'note_id = ?',
      whereArgs: [noteId],
      orderBy: 'ordinal ASC',
    );
    return rows.map(NoteChunk.fromMap).toList();
  }

  Future<NoteChunk?> get(String id) async {
    final rows = await _db.query(
      'note_chunks',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : NoteChunk.fromMap(rows.first);
  }

  Future<List<NoteChunk>> neighbors(NoteChunk chunk, {int radius = 1}) async {
    final rows = await _db.query(
      'note_chunks',
      where: 'note_id = ? AND ordinal >= ? AND ordinal <= ?',
      whereArgs: [chunk.noteId, chunk.ordinal - radius, chunk.ordinal + radius],
      orderBy: 'ordinal ASC',
    );
    return rows.map(NoteChunk.fromMap).toList();
  }

  Future<List<({NoteChunk chunk, double rank})>> searchFts(
    String query, {
    int limit = 40,
  }) async {
    final ftsQuery = _toFtsQuery(query);
    if (ftsQuery.isEmpty) return [];
    if (ftsAvailable) {
      try {
        final rows = await _db.rawQuery(
          '''
          SELECT c.*, bm25(note_chunks_fts) AS rank
          FROM note_chunks_fts f
          JOIN note_chunks c ON c.id = f.chunk_id
          WHERE note_chunks_fts MATCH ?
          ORDER BY rank ASC
          LIMIT ?
          ''',
          [ftsQuery, limit],
        );
        return rows
            .map(
              (row) => (
                chunk: NoteChunk.fromMap(row),
                rank: (row['rank'] as num?)?.toDouble() ?? 0,
              ),
            )
            .toList();
      } catch (_) {
        // Fall through to LIKE.
      }
    }
    final fallback = await searchLike(query, limit: limit);
    return fallback.map((c) => (chunk: c, rank: 0.0)).toList();
  }

  Future<List<NoteChunk>> searchLike(String query, {int limit = 40}) async {
    final terms = TextTools.searchTerms(query).take(6).toList();
    if (terms.isEmpty) return [];
    final clauses = <String>[];
    final args = <Object?>[];
    for (final term in terms) {
      clauses.add('(content LIKE ? OR heading LIKE ?)');
      args
        ..add('%$term%')
        ..add('%$term%');
    }
    final rows = await _db.query(
      'note_chunks',
      where: clauses.join(' OR '),
      whereArgs: args,
      limit: limit,
    );
    return rows.map(NoteChunk.fromMap).toList();
  }

  Future<List<NoteChunk>> withEmbeddings({int limit = 20000}) async {
    final rows = await _db.query(
      'note_chunks',
      columns: [
        'id',
        'note_id',
        'ordinal',
        'heading',
        'content',
        'token_count',
        'content_hash',
        'embedding',
        'embedding_model',
        'created_at',
      ],
      where: 'embedding IS NOT NULL',
      limit: limit,
    );
    return rows.map(NoteChunk.fromMap).toList();
  }

  Future<List<NoteChunk>> missingEmbeddings({int limit = 32}) async {
    final rows = await _db.query(
      'note_chunks',
      where: 'embedding IS NULL',
      orderBy: 'created_at ASC',
      limit: limit,
    );
    return rows.map(NoteChunk.fromMap).toList();
  }

  Future<void> setEmbedding(
    String chunkId,
    List<double> embedding,
    String model,
  ) async {
    await _db.update(
      'note_chunks',
      {'embedding': EmbeddingBlob.encode(embedding), 'embedding_model': model},
      where: 'id = ?',
      whereArgs: [chunkId],
    );
  }

  /// Clears every stored vector so the next embedding pass re-embeds the
  /// corpus with the newly selected model variant.
  Future<void> clearEmbeddings() async {
    await _db.update('note_chunks', {
      'embedding': null,
      'embedding_model': null,
    });
  }

  Future<int> count() async {
    final result = await _db.rawQuery('SELECT COUNT(*) AS c FROM note_chunks');
    return (result.first['c'] as num?)?.toInt() ?? 0;
  }

  Future<Map<String, int>> stats() async {
    final rows = await _db.rawQuery('''
      SELECT COUNT(*) AS total,
        SUM(CASE WHEN embedding IS NOT NULL THEN 1 ELSE 0 END) AS embedded,
        COUNT(DISTINCT note_id) AS notes
      FROM note_chunks
    ''');
    final row = rows.first;
    return {
      'total': (row['total'] as num?)?.toInt() ?? 0,
      'embedded': (row['embedded'] as num?)?.toInt() ?? 0,
      'notes': (row['notes'] as num?)?.toInt() ?? 0,
    };
  }

  String _toFtsQuery(String query) {
    final searchable = TextTools.toSearchText(query);
    var tokens = searchable
        .split(' ')
        .where(
          (t) =>
              t.length >= 2 &&
              !_ftsKeywords.contains(t) &&
              !TextTools.searchStopwords.contains(t),
        )
        .toSet()
        .take(12)
        .toList();
    // A query made only of function words ("叫我什么") used to match half the
    // library on "什么"/"怎么" and drag those notes into the prompt. With every
    // token filtered out there is simply nothing to search for.
    if (tokens.isEmpty) {
      tokens = searchable
          .split(' ')
          .where((t) => t.length >= 2 && !_ftsKeywords.contains(t))
          .toSet()
          .take(12)
          .toList();
    }
    if (tokens.isEmpty) return '';
    return tokens.map((t) => '"${t.replaceAll('"', '')}"').join(' OR ');
  }

  static const _ftsKeywords = {'and', 'or', 'not', 'near'};
}
