// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:math' as math;

import 'package:uuid/uuid.dart';

import '../../ai/ai_client.dart';
import '../../ai/models.dart';
import '../../core/event_bus.dart';
import '../../core/json.dart';
import '../../core/logger.dart';
import '../../core/text_tools.dart';
import '../../data/database/memory_dao.dart';
import '../../domain/chunk.dart';
import '../../domain/memory.dart';
import '../prompts/agent_prompts.dart';
import 'memory_dedupe.dart';

/// A neighbouring memory that a candidate might be a paraphrase of.
class _Neighbor {
  const _Neighbor(this.memory, this.score, {required this.semantic});

  final Memory memory;
  final double score;

  /// True when [score] is a cosine; lexical scores use a different scale and
  /// therefore a different threshold.
  final bool semantic;
}

/// Read/write facade over the layered memory store. Retrieval combines full
/// text search, confidence, importance and recency; writes are deduplicated by
/// embedding before they reach the table and merged instead of appended.
class MemoryService {
  MemoryService({
    required this.dao,
    required this.events,
    this.embedder,
    this.aiClient,
    this.recallBudgetTokens = 1200,
  });

  final MemoryDao dao;
  final EventBus events;

  /// Optional: without it dedup falls back to lexical similarity, and without
  /// either the store behaves like the old "append and hope" version.
  final MemoryEmbedder? embedder;

  /// Only used by the memory centre to rewrite a merged memory in prose.
  final AiClient? Function()? aiClient;

  final int recallBudgetTokens;
  final Uuid _uuid = const Uuid();

  final Map<String, List<double>> _vectors = {};
  bool _vectorsLoaded = false;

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
    final accepted = candidates
        .where((c) => c.content.trim().isNotEmpty && c.title.trim().isNotEmpty)
        .where((c) => c.confidence >= 0.45)
        .toList();
    if (accepted.isEmpty) return [];

    final pool = await dao.list(
      layer: null,
      status: MemoryStatus.active,
      limit: 500,
    );
    final memories = List<Memory>.of(pool);
    final candidateVectors = await _embedTexts(
      accepted.map(_candidateText).toList(),
    );
    await _ensureVectors(memories);

    final saved = <Memory>[];
    final mergedIds = <String>[];
    var newCount = 0;

    for (var index = 0; index < accepted.length; index++) {
      final candidate = accepted[index];
      final vector =
          candidateVectors == null || index >= candidateVectors.length
          ? null
          : candidateVectors[index];

      final target = _hintedTarget(candidate, memories);
      final twin = target == null ? _titleTwin(candidate, memories) : null;
      final neighbor = (target == null && twin == null)
          ? _bestMatch(candidate, memories, vector)
          : null;

      if (target != null || twin != null) {
        // The hint/twin is authoritative, so there is no measured score.
        final merged = await _mergeInto(
          target ?? twin!,
          candidate,
          candidateVector: vector,
          semantic: false,
        );
        _replace(memories, merged);
        saved.add(merged);
        mergedIds.add(merged.id);
        continue;
      }

      if (neighbor != null && _shouldAutoMerge(neighbor)) {
        final merged = await _mergeInto(
          neighbor.memory,
          candidate,
          candidateVector: vector,
          score: neighbor.score,
          semantic: neighbor.semantic,
        );
        _replace(memories, merged);
        saved.add(merged);
        mergedIds.add(merged.id);
        continue;
      }

      final suspect =
          neighbor != null &&
              neighbor.semantic &&
              neighbor.score >= suspectDuplicateScore
          ? neighbor
          : null;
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
        meta: {
          if (candidate.reason != null) 'reason': candidate.reason,
          if (suspect != null) 'dupOf': suspect.memory.id,
          if (suspect != null)
            'dupScore': double.parse(suspect.score.toStringAsFixed(3)),
        },
      );
      await dao.upsert(memory);
      memories.add(memory);
      newCount++;
      if (vector != null && embedder != null) {
        _vectors[memory.id] = vector;
        await dao.saveVector(memory.id, vector, embedder!.model);
      }
      saved.add(memory);
    }

    if (saved.isNotEmpty) {
      events.publish(
        DomainEvent(
          type: 'memory.written',
          payload: {
            'count': saved.length,
            'new': newCount,
            'merged': mergedIds.length,
            'ids': saved.map((m) => m.id).toList(),
          },
        ),
      );
    }
    return saved;
  }

  /// Candidate ids the extractor may fold a new memory into.
  ///
  /// Ordered by current relevance so the digest stays inside a small prompt
  /// budget while still showing the preferences that apply every turn.
  Future<List<Memory>> promptCandidates({int limit = 32}) async {
    final pool = await dao.active(
      layers: const [MemoryLayer.semantic, MemoryLayer.procedural],
      limit: 240,
    );
    final now = DateTime.now();
    final sorted = pool.toList()
      ..sort(
        (a, b) =>
            b.relevanceScore(now: now).compareTo(a.relevanceScore(now: now)),
      );
    final result = <Memory>[];
    final seen = <String>{};
    for (final memory in sorted) {
      if (!seen.add(TextTools.toSearchText(memory.title))) continue;
      result.add(memory);
      if (result.length >= limit) break;
    }
    return result;
  }

  /// Groups of active memories that all describe the same thing.
  ///
  /// Requires embeddings; memories without a vector are skipped rather than
  /// compared on the wrong scale.
  Future<List<MemoryDuplicateGroup>> duplicateGroups({
    double threshold = duplicateGroupScore,
    int limit = 600,
  }) async {
    final memories = await dao.list(
      layer: null,
      status: MemoryStatus.active,
      limit: limit,
    );
    if (memories.length < 2) return [];
    await _ensureVectors(memories);
    final indexed = memories.where((m) => _vectors.containsKey(m.id)).toList();
    if (indexed.length < 2) return [];

    final count = indexed.length;
    final scores = List<List<double>>.generate(
      count,
      (_) => List<double>.filled(count, 0),
    );
    for (var i = 0; i < count; i++) {
      for (var j = i + 1; j < count; j++) {
        if (indexed[i].kind != indexed[j].kind) continue;
        final score = EmbeddingBlob.cosine(
          _vectors[indexed[i].id]!,
          _vectors[indexed[j].id]!,
        );
        scores[i][j] = score;
        scores[j][i] = score;
      }
    }
    final groups = clusterByCompleteLinkage(
      count: count,
      similarity: (a, b) => scores[a][b],
      threshold: threshold,
    );
    return [
      for (final group in groups)
        if (group.length > 1)
          MemoryDuplicateGroup(
            kind: indexed[group.first].kind,
            memories: [for (final i in group) indexed[i]],
          ),
    ];
  }

  /// Folds [mergedIds] into [keepId]. Used by the memory centre, where the user
  /// has confirmed the group.
  Future<Memory?> merge({
    required String keepId,
    required Iterable<String> mergedIds,
    String? content,
    String? title,
  }) async {
    final keep = await dao.get(keepId);
    if (keep == null) return null;
    final others = <Memory>[];
    for (final id in mergedIds) {
      if (id == keepId) continue;
      final memory = await dao.get(id);
      if (memory != null && memory.isActive) others.add(memory);
    }
    if (others.isEmpty && content == null) return keep;

    final replacement = content?.trim();
    final mergedContent = replacement != null && replacement.isNotEmpty
        ? TextTools.truncate(replacement, 500)
        : combineMemoryContent([keep.content, ...others.map((m) => m.content)]);
    var confidence = keep.confidence;
    var importance = keep.importance;
    for (final memory in others) {
      confidence = math.max(confidence, memory.confidence);
      importance = math.max(importance, memory.importance);
    }
    final mergedFrom = <String>{
      ..._stringList(keep.meta['mergedFrom']),
      ...others.map((m) => m.id),
    }.toList();
    final now = DateTime.now();
    final merged = keep.copyWith(
      title: (title != null && title.trim().isNotEmpty) ? title.trim() : null,
      content: mergedContent,
      tags: {
        for (final m in [keep, ...others]) ...m.tags,
      }.toList(),
      confidence: math.min(1.0, confidence + 0.04),
      importance: importance,
      updatedAt: now,
      meta: {
        ...keep.meta,
        'mergedFrom': mergedFrom,
        'mergeCount':
            (keep.meta['mergeCount'] as num? ?? 1).toInt() + others.length,
      },
    );
    await dao.upsert(merged);
    for (final memory in others) {
      await dao.updateFields(memory.id, {
        'status': MemoryStatus.archived.name,
        'meta': Json.encode({...memory.meta, 'mergedInto': keepId}),
      });
    }
    await dao.deleteVectors(others.map((m) => m.id));
    for (final memory in others) {
      _vectors.remove(memory.id);
    }
    await _syncVector(merged);
    events.publish(
      DomainEvent(
        type: 'memory.merged',
        payload: {
          'keepId': keepId,
          'mergedIds': others.map((m) => m.id).toList(),
        },
      ),
    );
    return merged;
  }

  /// Deterministic merge preview shown before the user confirms a group.
  String combinedContent(Iterable<Memory> memories) =>
      combineMemoryContent(memories.map((m) => m.content));

  /// Keeper-first preview: the chosen memory should lead the merged text, not
  /// whichever member the clustering happened to visit first.
  String combinedContentKeepingFirst(List<Memory> memories, String keepId) {
    final keeper = memories.where((m) => m.id == keepId).toList();
    final rest = memories.where((m) => m.id != keepId);
    return combineMemoryContent([
      for (final memory in keeper) memory.content,
      ...rest.map((m) => m.content),
    ]);
  }

  /// Rewrites a duplicate group into one memory in prose. Returns null when no
  /// model is configured or the call fails; callers fall back to
  /// [combinedContent].
  Future<String?> rewriteMergedContent(List<Memory> memories) async {
    if (memories.isEmpty) return null;
    final ai = aiClient?.call();
    if (ai == null) return null;
    final model = ai.config.fastModel ?? ai.config.defaultModel;
    try {
      final response = await ai.complete(
        AiRequest(
          model: model,
          messages: [
            const AiMessage(
              role: AiRole.system,
              content: AgentPrompts.memoryMergeSystem,
            ),
            AiMessage(
              role: AiRole.user,
              content: memories
                  .map((m) => '标题：${m.title}\n内容：${m.content}')
                  .join('\n\n'),
            ),
          ],
          tools: const [],
          toolChoice: AiToolChoice.none,
          temperature: 0.2,
          // A reasoning endpoint spends the budget on thinking first; a small
          // fixed value comes back with empty text (the compactor hit the same
          // wall). Ask for what the model actually has.
          maxOutputTokens: ai.config.maxOutputFor(model),
        ),
      );
      final text = response.text.trim();
      if (text.isEmpty) {
        AppLogger.instance.warn(
          'memory',
          'Memory merge rewrite returned no text',
        );
      }
      return text.isEmpty ? null : text;
    } catch (error, stack) {
      AppLogger.instance.warn(
        'memory',
        'Memory merge rewrite failed',
        error: error,
        stackTrace: stack,
      );
      return null;
    }
  }

  Future<void> archive(String id) async {
    await dao.updateFields(id, {'status': MemoryStatus.archived.name});
  }

  Future<void> delete(String id) async {
    _vectors.remove(id);
    await dao.delete(id);
  }

  Future<void> update(
    String id, {
    String? title,
    String? content,
    double? importance,
    MemoryStatus? status,
  }) async {
    final changes = title != null || content != null;
    await dao.updateFields(id, {
      'title': ?title,
      'content': ?content,
      'importance': ?importance,
      'status': ?status?.name,
    });
    if (changes) {
      // The stored vector no longer matches the text; drop it so the next
      // dedup pass re-embeds instead of comparing against stale numbers.
      _vectors.remove(id);
      await dao.deleteVector(id);
    }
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

  static List<String> _stringList(Object? value) {
    if (value is List) return value.map((e) => e.toString()).toList();
    return const [];
  }

  Future<int> count() => dao.count(status: MemoryStatus.active);

  // ---------------------------------------------------------------------------
  // Dedup internals
  // ---------------------------------------------------------------------------

  String _candidateText(MemoryCandidate candidate) =>
      '${candidate.title}：${candidate.content}';

  String _memoryText(Memory memory) => '${memory.title}：${memory.content}';

  Memory? _hintedTarget(MemoryCandidate candidate, List<Memory> memories) {
    final id = candidate.mergeIntoId;
    if (id == null || id.isEmpty) return null;
    for (final memory in memories) {
      // A kind mismatch means the extractor picked the wrong row; safer to run
      // normal matching than to fold a preference into a fact.
      if (memory.id == id && memory.isActive && memory.kind == candidate.kind) {
        return memory;
      }
    }
    return null;
  }

  /// Same kind and same normalized title means the same claim slot, even when
  /// the bodies are worded differently. This catches the pair the agent can
  /// produce on its own: a tool write "喜欢的颜色是天蓝色" followed by the
  /// extractor's "喜欢的颜色：天蓝色" within the same turn, which no embedding
  /// threshold can be trusted to merge when the engine is off.
  Memory? _titleTwin(MemoryCandidate candidate, List<Memory> memories) {
    final key = normalizeMemoryText(candidate.title);
    if (key.isEmpty) return null;
    for (final memory in memories) {
      if (!memory.isActive || memory.kind != candidate.kind) continue;
      if (normalizeMemoryText(memory.title) == key) return memory;
      if (memoryTitleOverlap(memory.title, candidate.title) >= titleTwinScore) {
        return memory;
      }
    }
    return null;
  }

  _Neighbor? _bestMatch(
    MemoryCandidate candidate,
    List<Memory> memories,
    List<double>? vector,
  ) {
    final targetText = _candidateText(candidate);
    _Neighbor? best;
    for (final memory in memories) {
      if (!memory.isActive || memory.kind != candidate.kind) continue;
      final stored = _vectors[memory.id];
      final double score;
      final bool semantic;
      if (vector != null && stored != null) {
        score = EmbeddingBlob.cosine(vector, stored);
        semantic = true;
      } else {
        score = TextTools.similarity(targetText, _memoryText(memory));
        semantic = false;
      }
      if (best == null || score > best.score) {
        best = _Neighbor(memory, score, semantic: semantic);
      }
    }
    return best;
  }

  bool _shouldAutoMerge(_Neighbor neighbor) => neighbor.semantic
      ? neighbor.score >= autoMergeScore
      : neighbor.score >= 0.72;

  Future<Memory> _mergeInto(
    Memory existing,
    MemoryCandidate candidate, {
    List<double>? candidateVector,
    double score = 1,
    bool semantic = true,
  }) async {
    final content = combineMemoryContent([existing.content, candidate.content]);
    final meta = {...existing.meta}
      ..remove('dupOf')
      ..remove('dupScore');
    if (semantic) {
      meta['lastMergeScore'] = double.parse(score.toStringAsFixed(3));
    }
    final merged = existing.copyWith(
      content: content,
      tags: {...existing.tags, ...candidate.tags}.toList(),
      confidence: math.min(
        1.0,
        math.max(existing.confidence, candidate.confidence) + 0.04,
      ),
      importance: math.max(existing.importance, candidate.importance),
      updatedAt: DateTime.now(),
      meta: {
        ...meta,
        'mergeCount': (existing.meta['mergeCount'] as num? ?? 1).toInt() + 1,
      },
    );
    await dao.upsert(merged);
    await _syncVector(
      merged,
      preferredText: candidate.content,
      preferredVector: candidateVector,
    );
    return merged;
  }

  void _replace(List<Memory> memories, Memory memory) {
    final index = memories.indexWhere((m) => m.id == memory.id);
    if (index >= 0) {
      memories[index] = memory;
    } else {
      memories.add(memory);
    }
  }

  Future<List<List<double>>?> _embedTexts(List<String> texts) async {
    if (texts.isEmpty) return null;
    final embeddings = embedder;
    if (embeddings == null) return null;
    try {
      final result = await embeddings.embed(texts);
      if (result == null || result.length != texts.length) return null;
      return result;
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadVectors() async {
    if (_vectorsLoaded) return;
    _vectorsLoaded = true;
    try {
      final stored = await dao.vectors();
      for (final entry in stored.entries) {
        _vectors.putIfAbsent(entry.key, () => entry.value);
      }
    } catch (_) {
      // A corrupt vector table only disables semantic dedup for this session.
    }
  }

  /// Backfills vectors for memories written before this feature existed (or by
  /// a run where the local engine was unavailable).
  Future<void> _ensureVectors(List<Memory> memories) async {
    await _loadVectors();
    final embeddings = embedder;
    if (embeddings == null) return;
    final missing = memories.where((m) => !_vectors.containsKey(m.id)).toList();
    if (missing.isEmpty) return;
    try {
      final vectors = await embeddings.embed(missing.map(_memoryText).toList());
      if (vectors == null || vectors.length != missing.length) return;
      for (var i = 0; i < missing.length; i++) {
        final vector = vectors[i];
        if (vector.isEmpty) continue;
        _vectors[missing[i].id] = vector;
        await dao.saveVector(missing[i].id, vector, embeddings.model);
      }
    } catch (_) {
      // Leave them unembedded; the next pass retries.
    }
  }

  /// Re-embeds [memory] after its text changed. Reuses an already computed
  /// vector when the final text is exactly the candidate text.
  Future<void> _syncVector(
    Memory memory, {
    String? preferredText,
    List<double>? preferredVector,
  }) async {
    final embeddings = embedder;
    if (embeddings == null) return;
    if (preferredVector != null &&
        preferredText != null &&
        preferredText.trim() == memory.content.trim()) {
      _vectors[memory.id] = preferredVector;
      await dao.saveVector(memory.id, preferredVector, embeddings.model);
      return;
    }
    try {
      final vectors = await embeddings.embed([_memoryText(memory)]);
      final vector = (vectors != null && vectors.isNotEmpty)
          ? vectors.first
          : null;
      if (vector == null || vector.isEmpty) {
        _vectors.remove(memory.id);
        await dao.deleteVector(memory.id);
        return;
      }
      _vectors[memory.id] = vector;
      await dao.saveVector(memory.id, vector, embeddings.model);
    } catch (_) {
      _vectors.remove(memory.id);
      await dao.deleteVector(memory.id);
    }
  }
}
