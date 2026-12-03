// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:math' as math;

import 'package:uuid/uuid.dart';

import '../../core/event_bus.dart';
import '../../core/text_tools.dart';
import '../../data/database/memory_dao.dart';
import '../../domain/memory.dart';

/// Read/write facade over the layered memory store. Retrieval combines full
/// text search, confidence, importance and recency; writes are deduplicated and
/// merged instead of blindly appended.
class MemoryService {
  MemoryService({
    required this.dao,
    required this.events,
    this.recallBudgetTokens = 1200,
  });

  final MemoryDao dao;
  final EventBus events;
  final int recallBudgetTokens;
  final Uuid _uuid = const Uuid();

  Future<List<Memory>> recall(
    String query, {
    int limit = 8,
    String? scope,
    bool includePinned = false,
    Iterable<MemoryLayer> layers = const [
      MemoryLayer.semantic,
      MemoryLayer.procedural,
      MemoryLayer.episodic,
    ],
  }) async {
    final active = await dao.active(layers: layers, scope: scope, limit: 120);
    if (active.isEmpty) return [];
    final matched = query.trim().isEmpty
        ? <Memory>[]
        : await dao.search(query, limit: 40);
    final byId = <String, Memory>{for (final m in active) m.id: m};
    for (final m in matched) {
      if (m.isActive) byId[m.id] = m;
    }
    final queryTerms = TextTools.searchTerms(query).toSet();
    final now = DateTime.now();

    final scored = byId.values.map((memory) {
      final haystack =
          '${memory.title} ${memory.content} ${memory.tags.join(' ')}';
      var boost = 0.0;
      for (final term in queryTerms) {
        if (haystack.contains(term)) boost += 0.08;
      }
      if (boost > 0.4) boost = 0.4;
      return (
        memory: memory,
        score: memory.relevanceScore(now: now, queryBoost: boost),
      );
    }).toList()..sort((a, b) => b.score.compareTo(a.score));

    final result = <Memory>[];
    final seen = <String>{};
    void add(Memory memory) {
      if (result.length >= limit) return;
      final key = TextTools.toSearchText(memory.title);
      if (!seen.add(key)) return;
      result.add(memory);
    }

    // Standing preferences apply every turn, so they must not compete with the
    // query for the last slot: "call me 哥哥" used to fall out of the block
    // whenever the question matched eight other memories.
    if (includePinned) {
      final pinned =
          active
              .where(
                (m) => m.kind == MemoryKind.preference && m.confidence >= 0.6,
              )
              .toList()
            ..sort((a, b) => b.importance.compareTo(a.importance));
      for (final memory in pinned.take(3)) {
        add(memory);
      }
    }
    for (final item in scored) {
      add(item.memory);
      if (result.length >= limit) break;
    }
    await dao.touch(result.map((m) => m.id));
    return result;
  }

  Future<List<Memory>> remember(
    List<MemoryCandidate> candidates, {
    String? sourceConversationId,
    String? sourceNoteId,
  }) async {
    final saved = <Memory>[];
    for (final candidate in candidates) {
      if (candidate.content.trim().isEmpty || candidate.title.trim().isEmpty) {
        continue;
      }
      if (candidate.confidence < 0.45) continue;
      final existing = await _findSimilar(candidate);
      if (existing != null) {
        final merged = existing.copyWith(
          content: _mergeContent(existing.content, candidate.content),
          tags: {...existing.tags, ...candidate.tags}.toList(),
          confidence: math.min(
            1.0,
            math.max(existing.confidence, candidate.confidence) + 0.04,
          ),
          importance: math.max(existing.importance, candidate.importance),
          updatedAt: DateTime.now(),
          meta: {
            ...existing.meta,
            'mergeCount':
                (existing.meta['mergeCount'] as num? ?? 1).toInt() + 1,
          },
        );
        await dao.upsert(merged);
        saved.add(merged);
      } else {
        final memory = Memory(
          id: _uuid.v4(),
          layer: candidate.layer,
          kind: candidate.kind,
          title: candidate.title,
          content: candidate.content,
          tags: candidate.tags,
          confidence: candidate.confidence.clamp(0, 1),
          importance: candidate.importance.clamp(0, 1),
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          expiresAt: candidate.expiresAt,
          sourceConversationId: sourceConversationId,
          sourceNoteId: sourceNoteId,
          scope: candidate.scope,
          meta: {if (candidate.reason != null) 'reason': candidate.reason},
        );
        await dao.upsert(memory);
        saved.add(memory);
      }
    }
    if (saved.isNotEmpty) {
      events.publish(
        DomainEvent(
          type: 'memory.written',
          payload: {
            'count': saved.length,
            'ids': saved.map((m) => m.id).toList(),
          },
        ),
      );
    }
    return saved;
  }

  Future<Memory?> _findSimilar(MemoryCandidate candidate) async {
    final pool = await dao.list(
      layer: candidate.layer,
      status: MemoryStatus.active,
      limit: 300,
    );
    final target = '${candidate.title} ${candidate.content}';
    Memory? best;
    var bestScore = 0.0;
    for (final memory in pool) {
      final similarity = TextTools.similarity(
        target,
        '${memory.title} ${memory.content}',
      );
      if (similarity > bestScore) {
        bestScore = similarity;
        best = memory;
      }
    }
    return bestScore >= 0.72 ? best : null;
  }

  String _mergeContent(String existing, String incoming) {
    if (existing.contains(incoming)) return existing;
    if (incoming.contains(existing)) return incoming;
    return '$existing\n$incoming';
  }

  Future<void> archive(String id) async {
    await dao.updateFields(id, {'status': MemoryStatus.archived.name});
  }

  Future<void> delete(String id) => dao.delete(id);

  Future<void> update(
    String id, {
    String? title,
    String? content,
    double? importance,
    MemoryStatus? status,
  }) async {
    await dao.updateFields(id, {
      if (title != null) 'title': title,
      if (content != null) 'content': content,
      if (importance != null) 'importance': importance,
      if (status != null) 'status': status.name,
    });
  }

  String formatForPrompt(List<Memory> memories) {
    if (memories.isEmpty) return '';
    final buffer = StringBuffer();
    var tokens = 0;
    for (final memory in memories) {
      final line = switch (memory.layer) {
        MemoryLayer.semantic =>
          '[${_kindLabel(memory.kind)}] ${memory.title}：${memory.content}',
        MemoryLayer.procedural => '[经验] ${memory.title}：${memory.content}',
        MemoryLayer.episodic => '[往期] ${memory.title}：${memory.content}',
        MemoryLayer.working => '[当前] ${memory.title}：${memory.content}',
      };
      final cost = TextTools.estimateTokens(line);
      if (tokens + cost > recallBudgetTokens) break;
      buffer.writeln('- $line');
      tokens += cost;
    }
    return buffer.toString().trim();
  }

  String _kindLabel(MemoryKind kind) => switch (kind) {
    MemoryKind.preference => '偏好',
    MemoryKind.fact => '事实',
    MemoryKind.person => '人物',
    MemoryKind.project => '项目',
    MemoryKind.event => '事件',
    MemoryKind.routine => '习惯',
    MemoryKind.lesson => '经验',
    MemoryKind.constraint => '约束',
    MemoryKind.profile => '画像',
  };

  Future<int> count() => dao.count(status: MemoryStatus.active);
}
