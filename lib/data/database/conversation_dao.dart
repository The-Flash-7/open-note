// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../core/json.dart';
import '../../domain/conversation.dart';
import 'app_database.dart';

class ConversationDao {
  ConversationDao(this._app);

  final AppDatabase _app;
  final Uuid _uuid = const Uuid();

  Database get _db => _app.db;

  Future<Conversation> create({
    String title = '新的对话',
    String mode = 'agent',
    String? specialistId,
  }) async {
    final now = DateTime.now();
    final conversation = Conversation(
      id: _uuid.v4(),
      title: title,
      createdAt: now,
      updatedAt: now,
      mode: mode,
      specialistId: specialistId,
    );
    await _db.insert('conversations', conversation.toMap());
    return conversation;
  }

  Future<Conversation?> get(String id) async {
    final rows = await _db.query(
      'conversations',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Conversation.fromMap(rows.first);
  }

  Future<List<Conversation>> list({
    int limit = 60,
    bool includeArchived = false,
  }) async {
    final rows = await _db.query(
      'conversations',
      where: includeArchived ? null : 'archived = 0',
      orderBy: 'pinned DESC, updated_at DESC',
      limit: limit,
    );
    return rows.map(Conversation.fromMap).toList();
  }

  Future<void> update(
    String id, {
    String? title,
    String? summary,
    int? summaryUpToSeq,
    bool? archived,
    bool? pinned,
    String? mode,
  }) async {
    final fields = <String, Object?>{
      'updated_at': DateTime.now().millisecondsSinceEpoch,
      if (title != null) 'title': title,
      if (summary != null) 'summary': summary,
      if (summaryUpToSeq != null) 'summary_up_to_seq': summaryUpToSeq,
      if (archived != null) 'archived': archived ? 1 : 0,
      if (pinned != null) 'pinned': pinned ? 1 : 0,
      if (mode != null) 'mode': mode,
    };
    await _db.update('conversations', fields, where: 'id = ?', whereArgs: [id]);
  }

  /// The rolling summary, oldest segment first.
  Future<List<ConversationSummary>> summaries(String conversationId) async {
    final rows = await _db.query(
      'conversation_summaries',
      where: 'conversation_id = ?',
      whereArgs: [conversationId],
      orderBy: 'seq_end ASC',
    );
    return rows.map(ConversationSummary.fromMap).toList();
  }

  /// Appends one summarised range. Earlier segments are never touched, which
  /// keeps the prompt prefix stable across compactions.
  Future<ConversationSummary> appendSummary({
    required String conversationId,
    required int seqStart,
    required int seqEnd,
    required String content,
  }) async {
    final segment = ConversationSummary(
      id: _uuid.v4(),
      conversationId: conversationId,
      seqStart: seqStart,
      seqEnd: seqEnd,
      content: content,
      createdAt: DateTime.now(),
    );
    await _db.insert('conversation_summaries', segment.toMap());
    await _syncSummaryFields(conversationId);
    return segment;
  }

  /// Replaces every segment with one condensed summary. Rare and deliberate:
  /// this is the only compaction path that breaks the cached prefix.
  Future<void> mergeSummaries({
    required String conversationId,
    required String content,
  }) async {
    final segments = await summaries(conversationId);
    if (segments.isEmpty) return;
    final merged = ConversationSummary(
      id: _uuid.v4(),
      conversationId: conversationId,
      seqStart: segments.first.seqStart,
      seqEnd: segments.last.seqEnd,
      content: content,
      createdAt: DateTime.now(),
    );
    await _db.transaction((txn) async {
      await txn.delete(
        'conversation_summaries',
        where: 'conversation_id = ?',
        whereArgs: [conversationId],
      );
      await txn.insert('conversation_summaries', merged.toMap());
    });
    await _syncSummaryFields(conversationId);
  }

  /// Keeps the legacy columns usable for anything that only reads one string
  /// (context estimation, exports): their value is the concatenated segments.
  Future<void> _syncSummaryFields(String conversationId) async {
    final segments = await summaries(conversationId);
    final text = segments.map((segment) => segment.content).join('\n\n');
    await _db.update(
      'conversations',
      {
        'summary': text.trim().isEmpty ? null : text,
        'summary_up_to_seq': segments.isEmpty ? 0 : segments.last.seqEnd,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [conversationId],
    );
  }

  Future<void> touch(String id) async {
    await _db.update(
      'conversations',
      {'updated_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> delete(String id) async {
    await _db.transaction((txn) async {
      await txn.delete(
        'messages',
        where: 'conversation_id = ?',
        whereArgs: [id],
      );
      await txn.delete(
        'conversation_summaries',
        where: 'conversation_id = ?',
        whereArgs: [id],
      );
      await txn.delete('conversations', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<ChatMessage> append(ChatMessage message) async {
    final seq = await nextSeq(message.conversationId);
    final stored = message.copyWith(
      seq: seq,
      createdAt: message.createdAt ?? DateTime.now(),
    );
    await _db.insert(
      'messages',
      stored.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await touch(stored.conversationId);
    return stored;
  }

  Future<int> nextSeq(String conversationId) async {
    final result = await _db.rawQuery(
      'SELECT MAX(seq) AS max_seq FROM messages WHERE conversation_id = ?',
      [conversationId],
    );
    return (Json.asInt(result.first['max_seq']) ?? 0) + 1;
  }

  Future<void> updateMessage(String id, Map<String, Object?> fields) async {
    await _db.update('messages', fields, where: 'id = ?', whereArgs: [id]);
  }

  Future<ChatMessage?> message(String id) async {
    final rows = await _db.query(
      'messages',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return ChatMessage.fromMap(rows.first);
  }

  Future<List<ChatMessage>> messages(
    String conversationId, {
    int limit = 1000,
    int? afterSeq,
  }) async {
    final rows = await _db.query(
      'messages',
      where: afterSeq == null
          ? 'conversation_id = ?'
          : 'conversation_id = ? AND seq > ?',
      whereArgs: afterSeq == null
          ? [conversationId]
          : [conversationId, afterSeq],
      orderBy: 'seq ASC',
      limit: limit,
    );
    return rows.map(ChatMessage.fromMap).toList();
  }

  Future<List<ChatMessage>> tailMessages(
    String conversationId,
    int count,
  ) async {
    final rows = await _db.query(
      'messages',
      where: 'conversation_id = ?',
      whereArgs: [conversationId],
      orderBy: 'seq DESC',
      limit: count,
    );
    final messages = rows.map(ChatMessage.fromMap).toList();
    return messages.reversed.toList();
  }

  Future<void> deleteAfter(String conversationId, int seq) async {
    await _db.delete(
      'messages',
      where: 'conversation_id = ? AND seq > ?',
      whereArgs: [conversationId, seq],
    );
  }

  Future<int> messageCount(String conversationId) async {
    final result = await _db.rawQuery(
      'SELECT COUNT(*) AS c FROM messages WHERE conversation_id = ?',
      [conversationId],
    );
    return (result.first['c'] as num?)?.toInt() ?? 0;
  }

  Future<List<Conversation>> search(String query, {int limit = 20}) async {
    final like = '%$query%';
    final rows = await _db.rawQuery(
      '''
      SELECT DISTINCT c.* FROM conversations c
      LEFT JOIN messages m ON m.conversation_id = c.id
      WHERE c.title LIKE ? OR m.content LIKE ?
      ORDER BY c.updated_at DESC
      LIMIT ?
      ''',
      [like, like, limit],
    );
    return rows.map(Conversation.fromMap).toList();
  }
}
