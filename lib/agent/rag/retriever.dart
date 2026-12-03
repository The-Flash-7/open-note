// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../../core/text_tools.dart';
import '../../data/database/chunk_dao.dart';
import '../../data/database/note_dao.dart';
import '../../domain/chunk.dart';
import '../../domain/tool_call.dart';
import '../../services/embedding_client.dart';

class RetrievedChunk {
  const RetrievedChunk({
    required this.chunk,
    required this.noteTitle,
    required this.score,
    required this.citation,
    this.vectorScore = 0,
    this.keywordScore = 0,
    this.weak = false,
    this.expandedContent,
  });

  final NoteChunk chunk;
  final String noteTitle;
  final double score;
  final Citation citation;
  final double vectorScore;
  final double keywordScore;

  /// Admitted by the weak fallback: related enough to be worth a look, not
  /// strong enough to claim the question is answered by the note.
  final bool weak;

  /// Small-to-big context: the section (or the whole short note) around the
  /// matched chunk. Prompt evidence uses this; the citation keeps the precise
  /// snippet so the jump target stays on the matching passage.
  final String? expandedContent;

  String get context =>
      (expandedContent != null && expandedContent!.trim().isNotEmpty)
      ? expandedContent!
      : chunk.content;
}

/// Decides which retrieved chunks are relevant enough to put in the prompt.
///
/// Rank fusion alone was the wrong tool: RRF compares ranks, not distances, so
/// a chunk that barely matched "什么时候" could outrank a chunk whose embedding
/// was clearly closer, and the top-K always returned K chunks even when the
/// user asked about something no note covered. This gate looks at the shape of
/// the similarity distribution instead:
///
/// * a real match stands out from the corpus (top minus median is large);
/// * a query full of rare, literal terms can still be answered by the keyword
///   leg even when the embedding is flat (short queries like "C→W").
///
/// Only then are individual chunks admitted, by cosine distance with a small
/// bonus for the best lexical ranks. Everything else is dropped, which is what
/// keeps unrelated notes and their tokens out of the request.
class RagRelevance {
  const RagRelevance._();

  /// How far the best cosine has to sit above the corpus median before the
  /// semantic leg is trusted. On the 3.0.20 index a real match is +0.16 or
  /// more, while vague questions ("你好", "周报怎么写") also reach +0.12-0.16
  /// because a generic README chunk sits near the embedding centroid.
  static const double signalMargin = 0.12;

  /// Above this margin the semantic signal is unambiguous and no literal
  /// support is needed (paraphrases, cross-language phrasing).
  static const double strongMargin = 0.20;

  /// Below [strongMargin], a query must also hit the lexical leg. -4 is where
  /// "红烧肉" (-3.37, no such note) separates from "Flutter 构建" (-4.47).
  static const double gateBm25 = -4.0;

  /// Accepted chunks sit in the top part of the (top - median) band.
  static const double vectorFloorFactor = 0.6;

  /// Lexical rescue: only the first few FTS hits, and only those far enough
  /// from the corpus median to mean something.
  static const int rescueRank = 3;
  static const double rescueBm25 = -8.0;
  static const double rescueCosineFactor = 0.2;

  /// Weak fallback. When nothing stands out, the best few chunks are still
  /// returned if the query has a literal foothold and the first hit is
  /// meaningfully ahead of the second. This is deliberately conservative:
  /// unrelated questions score a flat 0.10-0.12 margin too, and without the
  /// lexical requirement this tier would resurrect the junk citations.
  static const double weakMargin = 0.08;
  static const double weakGap = 0.02;
  static const double weakMinCosine = 0.50;
  static const double weakBm25 = -6.0;
  static const double weakBand = 0.02;
  static const int weakLimit = 2;

  static bool weakAllowed({
    required double top,
    required double second,
    required double median,
    required double bestBm25,
  }) {
    if (top < weakMinCosine) return false;
    if (top - median < weakMargin) return false;
    if (top - second < weakGap) return false;
    return bestBm25 <= weakBm25;
  }

  /// Whether this query looks like it has any note evidence at all.
  static bool hasSignal({
    required double top,
    required double median,
    required double bestBm25,
  }) {
    if (top <= 0) return false;
    final margin = top - median;
    if (margin >= strongMargin) return true;
    if (bestBm25 <= rescueBm25) return true;
    return margin >= signalMargin && bestBm25 <= gateBm25;
  }

  static double floorFor({required double top, required double median}) =>
      median + vectorFloorFactor * (top - median);

  /// Whether one chunk may enter the final list.
  static bool accepts({
    required double cosine,
    required int keywordRank,
    required double bm25,
    required double top,
    required double median,
  }) {
    final margin = top - median;
    final rescued =
        keywordRank > 0 && keywordRank <= rescueRank && bm25 <= rescueBm25;
    if (margin < signalMargin) {
      // Nothing stands out semantically; only a strong literal hit counts.
      return rescued && cosine >= median;
    }
    // In the moderate band a generic chunk can win on cosine alone: a README
    // section sits near the embedding centroid and beat real notes for "你好"
    // and "怎么做红烧肉". Require at least one query term in the chunk; a
    // genuinely different phrasing has to clear [strongMargin] instead.
    if (margin < strongMargin && keywordRank == 0) return false;
    final floor = floorFor(top: top, median: median);
    if (cosine >= floor) return true;
    return rescued && cosine >= floor - margin * rescueCosineFactor;
  }

  /// Final order: similarity first, plus a small push for the best lexical
  /// ranks so an exact term hit outranks a marginally closer generic chunk.
  /// A clearly closer chunk still wins.
  static double score({required double cosine, required int keywordRank}) {
    final bonus = switch (keywordRank) {
      1 => 0.05,
      2 => 0.03,
      3 => 0.015,
      _ => 0.0,
    };
    return cosine + bonus;
  }
}

/// Hybrid retrieval: BM25 over FTS5 + cosine over local embeddings, filtered
/// by [RagRelevance] and deduplicated per note.
class RagRetriever {
  RagRetriever({
    required this.chunks,
    required this.notes,
    required this.embeddings,
    this.maxPerNote = 3,
    bool Function()? hybridSearch,
  }) : _hybridSearch = hybridSearch ?? (() => true);

  final ChunkDao chunks;
  final NoteDao notes;
  final EmbeddingClient embeddings;
  final int maxPerNote;

  /// The user can turn the semantic leg off; keyword-only retrieval is then
  /// used, which is also the fallback when no embedding model is available.
  final bool Function() _hybridSearch;

  Future<List<RetrievedChunk>> retrieve(
    String query, {
    int topK = 8,
    String? noteId,
    Set<String>? excludeNoteIds,
  }) async {
    if (query.trim().isEmpty) return [];

    final keyword = await chunks.searchFts(query, limit: topK * 5);
    final keywordRank = <String, int>{};
    final keywordBm25 = <String, double>{};
    var bestBm25 = 0.0;
    for (var i = 0; i < keyword.length; i++) {
      final item = keyword[i];
      if (noteId != null && item.chunk.noteId != noteId) continue;
      keywordRank.putIfAbsent(item.chunk.id, () => i + 1);
      keywordBm25[item.chunk.id] = item.rank;
      if (bestBm25 == 0 || item.rank < bestBm25) bestBm25 = item.rank;
    }

    final vector = _hybridSearch()
        ? await _vectorSearch(query, noteId: noteId)
        : const <({NoteChunk chunk, double score})>[];
    final excluded = {...?excludeNoteIds};

    // No embeddings at all (index still warming up, or the engine is off):
    // fall back to the lexical order rather than returning nothing.
    if (vector.isEmpty) {
      return _fromKeywordOnly(
        keyword,
        topK: topK,
        excluded: excluded,
        noteId: noteId,
      );
    }

    final top = vector.first.score;
    final second = vector.length > 1 ? vector[1].score : 0.0;
    // `vector` is sorted by score, so the middle element is the median.
    final median = vector[vector.length ~/ 2].score;
    final strong = RagRelevance.hasSignal(
      top: top,
      median: median,
      bestBm25: bestBm25,
    );

    final ranked = <_Fused>[];
    var weakMode = false;
    if (strong) {
      for (final hit in vector) {
        if (excluded.contains(hit.chunk.noteId)) continue;
        final rank = keywordRank[hit.chunk.id] ?? 0;
        final bm25 = keywordBm25[hit.chunk.id] ?? 0;
        if (!RagRelevance.accepts(
          cosine: hit.score,
          keywordRank: rank,
          bm25: bm25,
          top: top,
          median: median,
        )) {
          continue;
        }
        ranked.add(
          _Fused(hit.chunk)
            ..vectorScore = hit.score
            ..keywordRank = rank
            ..keywordScore = bm25
            ..fusedScore = RagRelevance.score(
              cosine: hit.score,
              keywordRank: rank,
            ),
        );
      }
    }

    // Nothing stood out. Rather than returning an empty answer, keep the top
    // one or two chunks that are both ahead of the corpus and lexically
    // supported. They are marked weak so the prompt can hedge instead of
    // presenting them as the answer.
    if (ranked.isEmpty &&
        RagRelevance.weakAllowed(
          top: top,
          second: second,
          median: median,
          bestBm25: bestBm25,
        )) {
      weakMode = true;
      final notesSeen = <String>{};
      for (final hit in vector) {
        if (hit.score < top - RagRelevance.weakBand) break;
        if (excluded.contains(hit.chunk.noteId)) continue;
        final rank = keywordRank[hit.chunk.id] ?? 0;
        if (rank == 0) continue;
        if (!notesSeen.add(hit.chunk.noteId)) continue;
        ranked.add(
          _Fused(hit.chunk)
            ..vectorScore = hit.score
            ..keywordRank = rank
            ..keywordScore = keywordBm25[hit.chunk.id] ?? 0
            ..fusedScore = hit.score,
        );
        if (ranked.length >= RagRelevance.weakLimit) break;
      }
    }
    if (ranked.isEmpty) return [];
    ranked.sort((a, b) => b.fusedScore.compareTo(a.fusedScore));

    final noteRows = await notes.notesByIds(
      ranked.map((e) => e.chunk.noteId).toSet(),
    );
    final titles = {for (final note in noteRows) note.id: note.title};
    final siblings = <String, List<NoteChunk>>{
      for (final note in noteRows) note.id: await chunks.byNote(note.id),
    };

    final selected = <_Fused>[];
    final perNote = <String, int>{};
    final wholeNotes = <String>{};
    for (final item in ranked) {
      final title = titles[item.chunk.noteId];
      if (title == null) continue; // Deleted or stale index.
      if (wholeNotes.contains(item.chunk.noteId)) continue;
      if ((perNote[item.chunk.noteId] ?? 0) >= maxPerNote) continue;
      perNote[item.chunk.noteId] = (perNote[item.chunk.noteId] ?? 0) + 1;
      selected.add(item);
      // A short note is cheap enough to hand over in full; retrieving three
      // separate fragments of it would only repeat the same text.
      final rows = siblings[item.chunk.noteId] ?? const <NoteChunk>[];
      final tokens = rows.fold<int>(0, (sum, chunk) => sum + chunk.tokenCount);
      if (tokens > 0 && tokens <= _wholeNoteTokens) {
        wholeNotes.add(item.chunk.noteId);
      }
      if (selected.length >= topK) break;
    }

    final result = <RetrievedChunk>[];
    for (var i = 0; i < selected.length; i++) {
      final item = selected[i];
      final title = titles[item.chunk.noteId]!;
      result.add(
        RetrievedChunk(
          chunk: item.chunk,
          noteTitle: title,
          score: item.fusedScore,
          vectorScore: item.vectorScore,
          keywordScore: item.keywordScore,
          weak: weakMode,
          expandedContent: i < _expandedResults
              ? _sectionAround(
                  item.chunk,
                  siblings[item.chunk.noteId] ?? const <NoteChunk>[],
                )
              : null,
          citation: Citation(
            noteId: item.chunk.noteId,
            chunkId: item.chunk.id,
            title: title,
            snippet: TextTools.truncate(item.chunk.content, 220),
            score: item.fusedScore,
          ),
        ),
      );
    }
    return result;
  }

  /// Small-to-big: the match is the chunk, the prompt gets the surrounding
  /// section (or the whole note when it is short). A section that was split at
  /// 420 tokens is still read as one block; a long note does not drag its
  /// whole body in.
  static const int _wholeNoteTokens = 1400;
  static const int _sectionTokens = 900;
  static const int _expandedResults = 3;

  String _sectionAround(NoteChunk hit, List<NoteChunk> siblings) {
    if (siblings.isEmpty) return hit.content;
    final total = siblings.fold<int>(0, (sum, chunk) => sum + chunk.tokenCount);
    if (total <= _wholeNoteTokens) {
      return siblings.map((chunk) => chunk.content).join('\n\n');
    }
    final index = siblings.indexWhere((chunk) => chunk.id == hit.id);
    if (index < 0) return hit.content;
    final parts = <NoteChunk>[siblings[index]];
    var used = siblings[index].tokenCount;
    var left = index - 1;
    var right = index + 1;
    while (true) {
      var moved = false;
      if (right < siblings.length &&
          siblings[right].heading == hit.heading &&
          used + siblings[right].tokenCount <= _sectionTokens) {
        parts.add(siblings[right]);
        used += siblings[right].tokenCount;
        right++;
        moved = true;
      }
      if (left >= 0 &&
          siblings[left].heading == hit.heading &&
          used + siblings[left].tokenCount <= _sectionTokens) {
        parts.insert(0, siblings[left]);
        used += siblings[left].tokenCount;
        left--;
        moved = true;
      }
      if (!moved) break;
    }
    return parts.map((chunk) => chunk.content).join('\n\n');
  }

  Future<List<RetrievedChunk>> _fromKeywordOnly(
    List<({NoteChunk chunk, double rank})> keyword, {
    required int topK,
    required Set<String> excluded,
    String? noteId,
  }) async {
    final rows = await notes.notesByIds(
      keyword.map((e) => e.chunk.noteId).toSet(),
    );
    final titles = {for (final note in rows) note.id: note.title};
    final result = <RetrievedChunk>[];
    final perNote = <String, int>{};
    for (var i = 0; i < keyword.length; i++) {
      final item = keyword[i];
      if (excluded.contains(item.chunk.noteId)) continue;
      if ((perNote[item.chunk.noteId] ?? 0) >= maxPerNote) continue;
      final title = titles[item.chunk.noteId];
      if (title == null) continue;
      perNote[item.chunk.noteId] = (perNote[item.chunk.noteId] ?? 0) + 1;
      final score = 1 / (i + 1);
      result.add(
        RetrievedChunk(
          chunk: item.chunk,
          noteTitle: title,
          score: score,
          keywordScore: item.rank,
          citation: Citation(
            noteId: item.chunk.noteId,
            chunkId: item.chunk.id,
            title: title,
            snippet: TextTools.truncate(item.chunk.content, 220),
            score: score,
          ),
        ),
      );
      if (result.length >= topK) break;
    }
    return result;
  }

  /// Every embedded chunk scored against the query, best first.
  ///
  /// The whole distribution is needed for [RagRelevance.hasSignal]; taking only
  /// the top-K first would hide how flat the query is.
  Future<List<({NoteChunk chunk, double score})>> _vectorSearch(
    String query, {
    String? noteId,
  }) async {
    final queryVector = await embeddings.embedOne(query);
    if (queryVector == null || queryVector.isEmpty) return [];

    final all = await chunks.withEmbeddings();
    if (all.isEmpty) return [];
    final scored = <({NoteChunk chunk, double score})>[];
    for (final chunk in all) {
      if (noteId != null && chunk.noteId != noteId) continue;
      final vector = chunk.embedding;
      if (vector == null || vector.length != queryVector.length) continue;
      final score = _cosine(queryVector, vector);
      if (score <= 0.02) continue;
      scored.add((chunk: chunk, score: score));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored;
  }

  double _cosine(List<double> a, List<double> b) {
    var dot = 0.0;
    var na = 0.0;
    var nb = 0.0;
    final length = a.length < b.length ? a.length : b.length;
    for (var i = 0; i < length; i++) {
      dot += a[i] * b[i];
      na += a[i] * a[i];
      nb += b[i] * b[i];
    }
    if (na == 0 || nb == 0) return 0;
    return dot / (_sqrt(na) * _sqrt(nb));
  }

  double _sqrt(double value) {
    if (value <= 0) return 0;
    var x = value;
    var y = (x + 1) / 2;
    while ((y - x).abs() > 1e-12) {
      x = y;
      y = (x + value / x) / 2;
    }
    return x;
  }

  String formatContext(List<RetrievedChunk> results) {
    if (results.isEmpty) return '（没有检索到相关笔记）';
    final buffer = StringBuffer();
    for (var i = 0; i < results.length; i++) {
      final item = results[i];
      buffer.writeln(
        '[S${i + 1}] 笔记《${item.noteTitle}》'
        '${item.chunk.heading == null || item.chunk.heading!.isEmpty ? '' : ' · ${item.chunk.heading}'}',
      );
      buffer.writeln(item.chunk.content.trim());
      buffer.writeln();
    }
    return buffer.toString().trim();
  }
}

class _Fused {
  _Fused(this.chunk);
  final NoteChunk chunk;
  int keywordRank = 0;
  int vectorRank = 0;
  double keywordScore = 0;
  double vectorScore = 0;
  double fusedScore = 0;
}
