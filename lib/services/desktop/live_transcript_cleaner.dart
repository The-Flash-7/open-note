// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

/// Merges the partial hypotheses produced by live microphone recognition.
///
/// SFSpeechRecognizer reports each phrase as a series of near-duplicate
/// hypotheses: it may first say `最后成的笔记`, then `最后生成的笔记不不能`,
/// then the complete sentence. Keeping every line would preserve the content
/// but repeat the same words. This pass keeps the best version of each phrase
/// and drops one-character fragments and covered duplicates.
String cleanLiveTranscript(String raw) {
  final lines = raw
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();
  final merged = <String>[];

  for (final line in lines) {
    if (line.runes.length <= 1) continue;
    if (merged.isEmpty) {
      merged.add(line);
      continue;
    }
    final previous = merged.last;
    final length = line.runes.length;
    final previousLength = previous.runes.length;

    if (line == previous || previous.contains(line)) continue;
    if (line.contains(previous)) {
      merged[merged.length - 1] = line;
      continue;
    }
    // A short marker such as `第三句` is followed by the sentence it
    // introduces. Keep the longer continuation instead of a separate line.
    if (previousLength <= 4 && length > previousLength) {
      merged[merged.length - 1] = line;
      continue;
    }

    final shortest = length < previousLength ? length : previousLength;
    final prefix = _commonPrefix(line, previous);
    if (shortest >= 3 && prefix / shortest >= 0.7) {
      merged[merged.length - 1] = length >= previousLength ? line : previous;
      continue;
    }
    if (shortest >= 3 && prefix >= 2 && (length - previousLength).abs() <= 1) {
      merged[merged.length - 1] = line;
      continue;
    }
    // Similar-looking sentences with a different opening (第一句 / 第二句)
    // are separate sentences, so only compare edits when at least two leading
    // characters match.
    if (shortest >= 4 && prefix >= 2) {
      final longest = length > previousLength ? length : previousLength;
      final similarity = 1 - _editDistance(line, previous) / longest;
      if (similarity >= 0.55) {
        merged[merged.length - 1] = line;
        continue;
      }
    }
    merged.add(line);
  }
  return merged.join('\n');
}

int _commonPrefix(String left, String right) {
  final a = left.runes.toList();
  final b = right.runes.toList();
  var count = 0;
  while (count < a.length && count < b.length && a[count] == b[count]) {
    count++;
  }
  return count;
}

int _editDistance(String left, String right) {
  final a = left.runes.toList();
  final b = right.runes.toList();
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  var previous = List<int>.generate(b.length + 1, (index) => index);
  var current = List<int>.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    current[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      current[j] = [
        previous[j] + 1,
        current[j - 1] + 1,
        previous[j - 1] + cost,
      ].reduce((value, element) => value < element ? value : element);
    }
    final swap = previous;
    previous = current;
    current = swap;
  }
  return previous[b.length];
}
