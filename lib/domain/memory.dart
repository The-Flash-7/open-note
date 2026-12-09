// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import '../core/json.dart';

enum MemoryLayer { working, episodic, semantic, procedural }

enum MemoryKind {
  preference,
  fact,
  person,
  project,
  event,
  routine,
  lesson,
  constraint,
  profile,
}

enum MemoryStatus { active, archived, conflicted, expired }

class Memory {
  const Memory({
    required this.id,
    required this.layer,
    required this.kind,
    required this.title,
    required this.content,
    this.tags = const [],
    this.confidence = 0.7,
    this.importance = 0.5,
    this.accessCount = 0,
    this.lastAccessedAt,
    this.createdAt,
    this.updatedAt,
    this.expiresAt,
    this.sourceConversationId,
    this.sourceNoteId,
    this.status = MemoryStatus.active,
    this.scope = 'global',
    this.meta = const {},
  });

  final String id;
  final MemoryLayer layer;
  final MemoryKind kind;
  final String title;
  final String content;
  final List<String> tags;
  final double confidence;
  final double importance;
  final int accessCount;
  final DateTime? lastAccessedAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? expiresAt;
  final String? sourceConversationId;
  final String? sourceNoteId;
  final MemoryStatus status;

  /// `global` or `note:<id>` for notebook-scoped memories.
  final String scope;
  final Map<String, Object?> meta;

  bool get isActive => status == MemoryStatus.active;

  double relevanceScore({DateTime? now, double queryBoost = 0}) {
    final reference = now ?? DateTime.now();
    final last = lastAccessedAt ?? updatedAt ?? createdAt;
    final days = last == null
        ? 30.0
        : reference.difference(last).inHours / 24.0.clamp(1, 365);
    final recency = 1 / (1 + days / 30);
    return (confidence * 0.35 +
            importance * 0.3 +
            recency * 0.2 +
            queryBoost * 0.15)
        .clamp(0, 1);
  }

  Memory copyWith({
    MemoryLayer? layer,
    MemoryKind? kind,
    String? title,
    String? content,
    List<String>? tags,
    double? confidence,
    double? importance,
    int? accessCount,
    DateTime? lastAccessedAt,
    DateTime? updatedAt,
    Object? expiresAt = _unset,
    MemoryStatus? status,
    String? scope,
    Map<String, Object?>? meta,
  }) {
    return Memory(
      id: id,
      layer: layer ?? this.layer,
      kind: kind ?? this.kind,
      title: title ?? this.title,
      content: content ?? this.content,
      tags: tags ?? this.tags,
      confidence: confidence ?? this.confidence,
      importance: importance ?? this.importance,
      accessCount: accessCount ?? this.accessCount,
      lastAccessedAt: lastAccessedAt ?? this.lastAccessedAt,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      expiresAt: expiresAt == _unset ? this.expiresAt : expiresAt as DateTime?,
      sourceConversationId: sourceConversationId,
      sourceNoteId: sourceNoteId,
      status: status ?? this.status,
      scope: scope ?? this.scope,
      meta: meta ?? this.meta,
    );
  }

  Map<String, Object?> toMap() => {
    'id': id,
    'layer': layer.name,
    'kind': kind.name,
    'title': title,
    'content': content,
    'tags': Json.encode(tags),
    'confidence': confidence,
    'importance': importance,
    'access_count': accessCount,
    'last_accessed_at': lastAccessedAt?.millisecondsSinceEpoch,
    'created_at': createdAt?.millisecondsSinceEpoch,
    'updated_at': updatedAt?.millisecondsSinceEpoch,
    'expires_at': expiresAt?.millisecondsSinceEpoch,
    'source_conversation_id': sourceConversationId,
    'source_note_id': sourceNoteId,
    'status': status.name,
    'scope': scope,
    'meta': Json.encode(meta),
  };

  factory Memory.fromMap(Map<String, Object?> map) => Memory(
    id: (map['id'] ?? '').toString(),
    layer: MemoryLayer.values.firstWhere(
      (l) => l.name == map['layer'],
      orElse: () => MemoryLayer.semantic,
    ),
    kind: MemoryKind.values.firstWhere(
      (k) => k.name == map['kind'],
      orElse: () => MemoryKind.fact,
    ),
    title: (map['title'] ?? '').toString(),
    content: (map['content'] ?? '').toString(),
    tags: Json.decodeList(map['tags'] as String?).cast<String>(),
    confidence: Json.asDouble(map['confidence']) ?? 0.7,
    importance: Json.asDouble(map['importance']) ?? 0.5,
    accessCount: Json.asInt(map['access_count']) ?? 0,
    lastAccessedAt: _date(map['last_accessed_at']),
    createdAt: _date(map['created_at']),
    updatedAt: _date(map['updated_at']),
    expiresAt: _date(map['expires_at']),
    sourceConversationId: map['source_conversation_id'] as String?,
    sourceNoteId: map['source_note_id'] as String?,
    status: MemoryStatus.values.firstWhere(
      (s) => s.name == map['status'],
      orElse: () => MemoryStatus.active,
    ),
    scope: (map['scope'] ?? 'global').toString(),
    meta: Json.decodeMap(map['meta'] as String?),
  );

  static DateTime? _date(Object? value) {
    final millis = Json.asInt(value);
    return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
  }
}

class MemoryCandidate {
  const MemoryCandidate({
    required this.kind,
    required this.title,
    required this.content,
    this.layer = MemoryLayer.semantic,
    this.tags = const [],
    this.confidence = 0.6,
    this.importance = 0.5,
    this.scope = 'global',
    this.expiresAt,
    this.reason,
    this.mergeIntoId,
  });

  final MemoryLayer layer;
  final MemoryKind kind;
  final String title;
  final String content;
  final List<String> tags;
  final double confidence;
  final double importance;
  final String scope;
  final DateTime? expiresAt;
  final String? reason;

  /// Existing memory this candidate should be folded into instead of inserted.
  /// Set by the extractor when it sees the same claim in the memory digest, so
  /// wording changes cannot create a near-duplicate.
  final String? mergeIntoId;
}

const _unset = Object();
