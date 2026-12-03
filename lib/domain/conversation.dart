// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../core/json.dart';
import 'attachment.dart';
import 'tool_call.dart';

enum MessageRole { system, user, assistant, tool }

enum MessageStatus { streaming, complete, error, cancelled }

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.conversationId,
    required this.role,
    this.content = '',
    this.thinking,
    this.toolCalls = const [],
    this.toolCallId,
    this.toolName,
    this.citations = const [],
    this.artifacts = const [],
    this.status = MessageStatus.complete,
    this.seq = 0,
    this.createdAt,
    this.meta = const {},
  });

  final String id;
  final String conversationId;
  final MessageRole role;
  final String content;
  final String? thinking;

  /// Assistant tool requests. Results live in separate [MessageRole.tool]
  /// messages keyed by [toolCallId] so the transcript can be replayed exactly.
  final List<ToolCall> toolCalls;
  final String? toolCallId;
  final String? toolName;
  final List<Citation> citations;
  final List<Artifact> artifacts;
  final MessageStatus status;
  final int seq;
  final DateTime? createdAt;
  final Map<String, Object?> meta;

  bool get isUser => role == MessageRole.user;
  bool get isAssistant => role == MessageRole.assistant;
  bool get isTool => role == MessageRole.tool;
  bool get isError => status == MessageStatus.error;

  ChatMessage copyWith({
    String? content,
    Object? thinking = _unset,
    List<ToolCall>? toolCalls,
    String? toolCallId,
    String? toolName,
    List<Citation>? citations,
    List<Artifact>? artifacts,
    MessageStatus? status,
    int? seq,
    DateTime? createdAt,
    Map<String, Object?>? meta,
  }) {
    return ChatMessage(
      id: id,
      conversationId: conversationId,
      role: role,
      content: content ?? this.content,
      thinking: thinking == _unset ? this.thinking : thinking as String?,
      toolCalls: toolCalls ?? this.toolCalls,
      toolCallId: toolCallId ?? this.toolCallId,
      toolName: toolName ?? this.toolName,
      citations: citations ?? this.citations,
      artifacts: artifacts ?? this.artifacts,
      status: status ?? this.status,
      seq: seq ?? this.seq,
      createdAt: createdAt ?? this.createdAt,
      meta: meta ?? this.meta,
    );
  }

  Map<String, Object?> toMap() => {
    'id': id,
    'conversation_id': conversationId,
    'role': role.name,
    'content': content,
    'thinking': thinking,
    'tool_calls': Json.encode(toolCalls.map((t) => t.toJson()).toList()),
    'tool_call_id': toolCallId,
    'tool_name': toolName,
    'citations': Json.encode(citations.map((c) => c.toJson()).toList()),
    'artifacts': Json.encode(artifacts.map((a) => a.toJson()).toList()),
    'status': status.name,
    'seq': seq,
    'created_at': createdAt?.millisecondsSinceEpoch,
    'meta': Json.encode(meta),
  };

  factory ChatMessage.fromMap(Map<String, Object?> map) => ChatMessage(
    id: (map['id'] ?? '').toString(),
    conversationId: (map['conversation_id'] ?? '').toString(),
    role: MessageRole.values.firstWhere(
      (r) => r.name == map['role'],
      orElse: () => MessageRole.assistant,
    ),
    content: (map['content'] ?? '').toString(),
    thinking: map['thinking'] as String?,
    toolCalls: Json.decodeList(
      map['tool_calls'] as String?,
    ).whereType<Map>().map((e) => ToolCall.fromJson(Json.asMap(e))).toList(),
    toolCallId: map['tool_call_id'] as String?,
    toolName: map['tool_name'] as String?,
    citations: Json.decodeList(
      map['citations'] as String?,
    ).whereType<Map>().map((e) => Citation.fromJson(Json.asMap(e))).toList(),
    artifacts: Json.decodeList(
      map['artifacts'] as String?,
    ).whereType<Map>().map((e) => Artifact.fromJson(Json.asMap(e))).toList(),
    status: MessageStatus.values.firstWhere(
      (s) => s.name == map['status'],
      orElse: () => MessageStatus.complete,
    ),
    seq: Json.asInt(map['seq']) ?? 0,
    createdAt: _date(map['created_at']),
    meta: Json.decodeMap(map['meta'] as String?),
  );

  static DateTime? _date(Object? value) {
    final millis = Json.asInt(value);
    return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
  }

  /// Neutral message shape used by provider adapters.
  Map<String, Object?> toProviderJson() => {
    'role': role.name,
    'content': content,
    if (toolCalls.isNotEmpty)
      'tool_calls': toolCalls
          .map(
            (t) => {
              'id': t.id,
              'type': 'function',
              'function': {'name': t.name, 'arguments': t.argumentsJson},
            },
          )
          .toList(),
    if (toolCallId != null) 'tool_call_id': toolCallId,
  };
}

class Conversation {
  const Conversation({
    required this.id,
    required this.title,
    this.createdAt,
    this.updatedAt,
    this.archived = false,
    this.mode = 'agent',
    this.specialistId,
    this.summary,
    this.summaryUpToSeq = 0,
    this.pinned = false,
    this.meta = const {},
  });

  final String id;
  final String title;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final bool archived;
  final String mode;
  final String? specialistId;
  final String? summary;
  final int summaryUpToSeq;
  final bool pinned;
  final Map<String, Object?> meta;

  Conversation copyWith({
    String? title,
    DateTime? updatedAt,
    bool? archived,
    String? mode,
    Object? specialistId = _unset,
    Object? summary = _unset,
    int? summaryUpToSeq,
    bool? pinned,
    Map<String, Object?>? meta,
  }) {
    return Conversation(
      id: id,
      title: title ?? this.title,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      archived: archived ?? this.archived,
      mode: mode ?? this.mode,
      specialistId: specialistId == _unset
          ? this.specialistId
          : specialistId as String?,
      summary: summary == _unset ? this.summary : summary as String?,
      summaryUpToSeq: summaryUpToSeq ?? this.summaryUpToSeq,
      pinned: pinned ?? this.pinned,
      meta: meta ?? this.meta,
    );
  }

  Map<String, Object?> toMap() => {
    'id': id,
    'title': title,
    'created_at': createdAt?.millisecondsSinceEpoch,
    'updated_at': updatedAt?.millisecondsSinceEpoch,
    'archived': archived ? 1 : 0,
    'mode': mode,
    'specialist_id': specialistId,
    'summary': summary,
    'summary_up_to_seq': summaryUpToSeq,
    'pinned': pinned ? 1 : 0,
    'meta': Json.encode(meta),
  };

  factory Conversation.fromMap(Map<String, Object?> map) => Conversation(
    id: (map['id'] ?? '').toString(),
    title: (map['title'] ?? '').toString(),
    createdAt: _date(map['created_at']),
    updatedAt: _date(map['updated_at']),
    archived: Json.asInt(map['archived']) == 1,
    mode: (map['mode'] ?? 'agent').toString(),
    specialistId: map['specialist_id'] as String?,
    summary: map['summary'] as String?,
    summaryUpToSeq: Json.asInt(map['summary_up_to_seq']) ?? 0,
    pinned: Json.asInt(map['pinned']) == 1,
    meta: Json.decodeMap(map['meta'] as String?),
  );

  static DateTime? _date(Object? value) {
    final millis = Json.asInt(value);
    return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
  }
}

/// One append-only piece of the rolling context summary.
///
/// Segments are written once and never rewritten, so a new compaction only
/// appends to the prompt prefix instead of invalidating everything after the
/// system message. They are merged into one (a rare, deliberate miss) once
/// there are too many of them.
class ConversationSummary {
  const ConversationSummary({
    required this.id,
    required this.conversationId,
    required this.seqStart,
    required this.seqEnd,
    required this.content,
    this.createdAt,
  });

  final String id;
  final String conversationId;

  /// First and last message sequence covered by this segment.
  final int seqStart;
  final int seqEnd;
  final String content;
  final DateTime? createdAt;

  Map<String, Object?> toMap() => {
    'id': id,
    'conversation_id': conversationId,
    'seq_start': seqStart,
    'seq_end': seqEnd,
    'content': content,
    'created_at': createdAt?.millisecondsSinceEpoch,
  };

  factory ConversationSummary.fromMap(Map<String, Object?> map) =>
      ConversationSummary(
        id: (map['id'] ?? '').toString(),
        conversationId: (map['conversation_id'] ?? '').toString(),
        seqStart: Json.asInt(map['seq_start']) ?? 0,
        seqEnd: Json.asInt(map['seq_end']) ?? 0,
        content: (map['content'] ?? '').toString(),
        createdAt: Conversation._date(map['created_at']),
      );
}

const _unset = Object();
