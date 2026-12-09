// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:math' as math;

import '../../core/text_tools.dart';
import '../../domain/memory.dart';
import '../../services/embedding_client.dart';

/// Semantic similarity needed by memory deduplication.
///
/// An interface (rather than [EmbeddingClient] directly) keeps the dedup tests
/// deterministic: they inject hand-written vectors instead of spinning up the
/// local engine.
abstract class MemoryEmbedder {
  String get model;

  Future<List<List<double>>?> embed(List<String> texts);
}

/// Adapts the app-wide [EmbeddingClient] to [MemoryEmbedder].
class ClientMemoryEmbedder implements MemoryEmbedder {
  ClientMemoryEmbedder(this.client);

  final EmbeddingClient client;

  @override
  String get model => client.modelName;

  @override
  Future<List<List<double>>?> embed(List<String> texts) => client.embed(texts);
}

/// Cosine above which two memories are treated as the same claim without
/// asking a model. Measured on 77 real memories: paraphrases of one claim sit
/// at 0.84–0.98, unrelated pairs top out near 0.72, so 0.93 only catches the
/// near-verbatim tail. Everything below is left to the extractor or the user.
const double autoMergeScore = 0.93;

/// Cosine above which a new memory is stored as a *suspected* duplicate of an
/// existing one (`meta.dupOf`). Visible in the memory centre, never merged
/// silently.
const double suspectDuplicateScore = 0.80;

/// Title overlap above which two memories are treated as the same claim slot
/// even when embeddings are unavailable. "喜欢的颜色：天蓝色" vs
/// "喜欢的颜色是天蓝色" scores 0.86 (the only difference is an inserted 是);
/// genuinely different claims on the same topic stay below 0.8.
const double titleTwinScore = 0.85;

/// Cosine used by "find duplicates" in the memory centre. Complete linkage
/// keeps a memory that mentions two topics from dragging the two clusters
/// together, which single linkage does at this threshold.
const double duplicateGroupScore = 0.85;

/// Groups indices whose members are all pairwise similar. Not single linkage:
/// a memory that legitimately touches two topics must not merge the two
/// clusters into one. Seeds are picked by degree so the result is stable.
List<List<int>> clusterByCompleteLinkage({
  required int count,
  required double Function(int a, int b) similarity,
  required double threshold,
}) {
  // Precompute adjacency once: the greedy loop below is then O(n²) instead of
  // O(n³) similarity calls, which matters when the memory centre has hundreds
  // of rows.
  final adjacent = List<List<bool>>.generate(
    count,
    (_) => List<bool>.filled(count, false),
  );
  for (var i = 0; i < count; i++) {
    for (var j = i + 1; j < count; j++) {
      if (similarity(i, j) >= threshold) {
        adjacent[i][j] = true;
        adjacent[j][i] = true;
      }
    }
  }
  int degreeOf(int i) {
    var degree = 0;
    for (var j = 0; j < count; j++) {
      if (adjacent[i][j]) degree++;
    }
    return degree;
  }

  final remaining = List<int>.generate(count, (i) => i);
  final groups = <List<int>>[];
  while (remaining.isNotEmpty) {
    var seed = remaining.first;
    var seedDegree = -1;
    for (final candidate in remaining) {
      final degree = degreeOf(candidate);
      if (degree > seedDegree) {
        seedDegree = degree;
        seed = candidate;
      }
    }
    if (seedDegree <= 0) {
      groups.add([seed]);
      remaining.remove(seed);
      continue;
    }
    final ordered = remaining.where((i) => adjacent[seed][i]).toList()
      ..sort((a, b) => similarity(seed, b).compareTo(similarity(seed, a)));
    final group = <int>[seed];
    for (final candidate in ordered) {
      if (group.every((member) => adjacent[candidate][member])) {
        group.add(candidate);
      }
    }
    groups.add(group);
    remaining.removeWhere(group.contains);
  }
  groups.sort((a, b) => b.length.compareTo(a.length));
  return groups;
}

/// A set of memories the user should review: all members describe one claim.
class MemoryDuplicateGroup {
  const MemoryDuplicateGroup({required this.kind, required this.memories});

  final MemoryKind kind;
  final List<Memory> memories;

  /// The member with the most usage wins: it is the one already injected into
  /// prompts, so keeping its id keeps any `dupOf` references valid.
  Memory get recommended {
    final sorted = [...memories]
      ..sort((a, b) {
        final byAccess = b.accessCount.compareTo(a.accessCount);
        if (byAccess != 0) return byAccess;
        final byImportance = b.importance.compareTo(a.importance);
        if (byImportance != 0) return byImportance;
        return (a.createdAt ?? DateTime(0)).compareTo(
          b.createdAt ?? DateTime(0),
        );
      });
    return sorted.first;
  }
}

/// Builds the content of a merged memory without the "偏好先给结论……偏好先给
/// 结论" repetition that plain string concatenation produced.
///
/// A part that already covers every other part wins verbatim (this is what the
/// extractor returns after rewriting); otherwise unique sentences are unioned
/// in input order.
String combineMemoryContent(Iterable<String> parts) {
  final values = parts.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  if (values.isEmpty) return '';
  if (values.length == 1) return values.first;

  final normalized = values.map(normalizeMemoryText).toList();
  for (var i = 0; i < values.length; i++) {
    if (normalized[i].isEmpty) continue;
    final coversEverything = List.generate(
      values.length,
      (j) => j,
    ).every((j) => j == i || normalized[i].contains(normalized[j]));
    if (coversEverything) return values[i];
  }

  final sentences = <String>[];
  final seen = <String>{};
  for (final value in values) {
    for (final sentence in _splitSentences(value)) {
      final key = normalizeMemoryText(sentence);
      if (key.isEmpty || !seen.add(key)) continue;
      sentences.add(sentence);
    }
  }
  if (sentences.isEmpty) return values.first;
  // Sentences already carry their terminator; only insert a separator when the
  // previous one has none (otherwise "偏好简洁" + "回答要短" would run together).
  var merged = '';
  for (final sentence in sentences) {
    if (merged.isEmpty) {
      merged = sentence;
      continue;
    }
    final separator = '。！？；.!?;'.contains(merged[merged.length - 1])
        ? ''
        : '\n';
    merged = '$merged$separator$sentence';
  }
  return TextTools.truncate(merged, 400);
}

/// Punctuation- and spacing-insensitive form used for comparisons, so
/// "喜欢的颜色：天蓝色" and "喜欢的颜色是天蓝色" collide.
/// Asymmetric overlap of two titles: how much of the shorter one appears in
/// the longer one. Unlike [TextTools.similarity] an inserted character does not
/// halve the score, which is what makes short Chinese titles comparable.
double memoryTitleOverlap(String a, String b) {
  final left = TextTools.toSearchText(a).split(' ').toSet();
  final right = TextTools.toSearchText(b).split(' ').toSet();
  if (left.length < 3 || right.length < 3) return 0;
  final common = left.intersection(right).length;
  return common / math.min(left.length, right.length);
}

String normalizeMemoryText(String input) => input.toLowerCase().replaceAll(
  RegExp(r'[\s，。！？；：、,.!?;:"“”‘’（）()\[\]【】《》…—\-~·|/\\]'),
  '',
);

List<String> _splitSentences(String text) {
  final result = <String>[];
  final buffer = StringBuffer();
  void flush() {
    final value = buffer.toString().trim();
    if (value.isNotEmpty) result.add(value);
    buffer.clear();
  }

  for (final rune in text.runes) {
    final char = String.fromCharCode(rune);
    if (char == '\n' || char == '\r') {
      flush();
      continue;
    }
    buffer.write(char);
    if ('。！？；.!?;'.contains(char)) flush();
  }
  flush();
  return result;
}
