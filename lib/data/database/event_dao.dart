// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../core/json.dart';
import 'app_database.dart';

class EventDao {
  EventDao(this._app);

  final AppDatabase _app;
  final Uuid _uuid = const Uuid();
  Database get _db => _app.db;

  Future<void> append({
    required String type,
    required Map<String, Object?> payload,
    String status = 'pending',
  }) async {
    await _db.insert('events', {
      'id': _uuid.v4(),
      'type': type,
      'payload': Json.encode(payload),
      'status': status,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<List<Map<String, Object?>>> pending({int limit = 50}) {
    return _db.query(
      'events',
      where: "status = 'pending'",
      orderBy: 'created_at ASC',
      limit: limit,
    );
  }

  Future<void> markProcessed(String id) async {
    await _db.update(
      'events',
      {
        'status': 'processed',
        'processed_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<List<Map<String, Object?>>> recent({int limit = 50}) {
    return _db.query('events', orderBy: 'created_at DESC', limit: limit);
  }
}

/// Lifetime usage of one conversation, plus what its requests reused from the
/// prompt cache.
///
/// `cached` in the provider's own usage payload is not trustworthy here: the
/// compatible endpoint returns no cache fields, so the figures come from the
/// harness's local prefix measurement (`PromptReuse`), which runs on the exact
/// bytes that were sent.
class ConversationUsage {
  const ConversationUsage({
    this.tokens = 0,
    this.runs = 0,
    this.cachePrompt = 0,
    this.cacheReused = 0,
    this.cacheRuns = 0,
    this.lastPrompt = 0,
    this.lastReused = 0,
  });

  static const empty = ConversationUsage();

  /// Total prompt + completion tokens of every recorded run.
  final int tokens;
  final int runs;

  /// Summed request size and reuse over the runs that were measured.
  final int cachePrompt;
  final int cacheReused;
  final int cacheRuns;

  /// The newest measured run, for the "last request" line.
  final int lastPrompt;
  final int lastReused;

  /// Share of the sent prefix that was cached, 0-1, or null when nothing has
  /// been measured yet.
  double? get cacheRate => cachePrompt > 0 ? cacheReused / cachePrompt : null;

  double? get lastRate => lastPrompt > 0 ? lastReused / lastPrompt : null;
}

class UsageDao {
  UsageDao(this._app);

  final AppDatabase _app;
  final Uuid _uuid = const Uuid();
  Database get _db => _app.db;

  Future<void> record({
    required String? runId,
    required String provider,
    required String model,
    required int promptTokens,
    required int completionTokens,
    required int totalTokens,
    Map<String, Object?> meta = const {},
  }) async {
    await _db.insert('usage_log', {
      'id': _uuid.v4(),
      'run_id': runId,
      'provider': provider,
      'model': model,
      'prompt_tokens': promptTokens,
      'completion_tokens': completionTokens,
      'total_tokens': totalTokens,
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'meta': Json.encode(meta),
    });
  }

  Future<Map<String, int>> totals({DateTime? since}) async {
    final where = since == null ? '' : 'WHERE created_at >= ?';
    final rows = await _db.rawQuery('''
      SELECT COALESCE(SUM(prompt_tokens), 0) AS prompt,
        COALESCE(SUM(completion_tokens), 0) AS completion,
        COALESCE(SUM(total_tokens), 0) AS total,
        COUNT(*) AS runs
      FROM usage_log $where
    ''', since == null ? null : [since.millisecondsSinceEpoch]);
    final row = rows.first;
    return {
      'prompt': (row['prompt'] as num?)?.toInt() ?? 0,
      'completion': (row['completion'] as num?)?.toInt() ?? 0,
      'total': (row['total'] as num?)?.toInt() ?? 0,
      'runs': (row['runs'] as num?)?.toInt() ?? 0,
    };
  }

  /// Token totals and cache reuse for one conversation.
  ///
  /// `usage_log` has no conversation column: a run is recorded once, after its
  /// final assistant message was written. So each row is attributed to the
  /// conversation of the newest assistant message that preceded it, which also
  /// gives sensible totals for runs recorded before this query existed.
  Future<ConversationUsage> forConversation(String conversationId) async {
    final rows = await _db.rawQuery(
      '''
      SELECT u.total_tokens AS total, u.meta AS meta
      FROM usage_log u
      WHERE (
        SELECT m.conversation_id FROM messages m
        WHERE m.created_at IS NOT NULL AND m.created_at <= u.created_at
          AND m.role = 'assistant'
        ORDER BY m.created_at DESC
        LIMIT 1
      ) = ?
      ORDER BY u.created_at ASC
    ''',
      [conversationId],
    );

    var tokens = 0;
    var runs = 0;
    var cachePrompt = 0;
    var cacheReused = 0;
    var cacheRuns = 0;
    var lastPrompt = 0;
    var lastReused = 0;
    for (final row in rows) {
      runs++;
      tokens += (row['total'] as num?)?.toInt() ?? 0;
      final cache = Json.asMap(
        Json.decodeMap(Json.asString(row['meta']))['cache'],
      );
      final prompt = Json.asInt(cache['prompt']) ?? 0;
      // `reuse` is what PromptReuse has always written; `reused` only ever
      // existed in an early test, and reading it here while the writer used
      // `reuse` is why every conversation reported a 0% hit rate.
      final reused =
          Json.asInt(cache['reuse']) ?? Json.asInt(cache['reused']) ?? 0;
      // A run with no previous prompt has no hit rate. Rows written before
      // `measured` existed are treated as measured only when they reused
      // something, which keeps the old data useful without inventing 0%s.
      final measured = cache.containsKey('measured')
          ? cache['measured'] == true
          : reused > 0;
      if (prompt <= 0 || !measured) continue;
      cachePrompt += prompt;
      cacheReused += reused.clamp(0, prompt);
      cacheRuns++;
      lastPrompt = prompt;
      lastReused = reused.clamp(0, prompt);
    }
    return ConversationUsage(
      tokens: tokens,
      runs: runs,
      cachePrompt: cachePrompt,
      cacheReused: cacheReused,
      cacheRuns: cacheRuns,
      lastPrompt: lastPrompt,
      lastReused: lastReused,
    );
  }

  Future<List<Map<String, Object?>>> recent({int limit = 100}) {
    return _db.query('usage_log', orderBy: 'created_at DESC', limit: limit);
  }
}
