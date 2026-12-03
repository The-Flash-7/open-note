// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' as crypto;

/// Text helpers shared by search, chunking, context management and security.
class TextTools {
  TextTools._();

  static final RegExp _cjk = RegExp(
    r'[\u3400-\u4DBF\u4E00-\u9FFF\uF900-\uFAFF]',
  );
  static final RegExp _whitespace = RegExp(r'\s+');

  static bool containsCjk(String input) => _cjk.hasMatch(input);

  static int cjkCount(String input) => _cjk.allMatches(input).length;

  /// A deliberately conservative token estimate. Overestimating is safer than
  /// overflowing a provider context window.
  static int estimateTokens(String text) {
    if (text.isEmpty) return 0;
    final cjk = cjkCount(text);
    final rest = text.replaceAll(_cjk, ' ');
    final words = rest.trim().isEmpty
        ? 0
        : rest.trim().split(_whitespace).length;
    final symbols =
        text.length - cjk - rest.replaceAll(RegExp(r'[^\s]'), '').length;
    return (cjk * 1.0 + words * 1.35 + symbols * 0.35).ceil() + 4;
  }

  static String truncate(
    String text,
    int maxChars, {
    String ellipsis = '…',
    bool keepTail = false,
  }) {
    if (text.length <= maxChars) return text;
    if (maxChars <= ellipsis.length) return text.substring(0, maxChars);
    if (!keepTail) {
      return '${text.substring(0, maxChars - ellipsis.length)}$ellipsis';
    }
    final half = (maxChars - ellipsis.length) ~/ 2;
    return '${text.substring(0, half)}$ellipsis${text.substring(text.length - half)}';
  }

  /// Truncates by estimated tokens rather than characters.
  static String truncateByTokens(
    String text,
    int maxTokens, {
    bool keepTail = false,
  }) {
    if (estimateTokens(text) <= maxTokens) return text;
    // 1 token ≈ 3.2 chars for mixed text; use a binary search for accuracy.
    var low = 0;
    var high = text.length;
    while (low < high) {
      final mid = (low + high + 1) ~/ 2;
      final candidate = keepTail
          ? text.substring(text.length - mid)
          : text.substring(0, mid);
      if (estimateTokens(candidate) <= maxTokens - 8) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    if (low >= text.length) return text;
    return keepTail
        ? '…${text.substring(text.length - low)}'
        : '${text.substring(0, low)}…';
  }

  static String normalizeWhitespace(String input) =>
      input.replaceAll('\r\n', '\n').replaceAll(_whitespace, ' ').trim();

  /// Expands CJK text into overlapping bigrams so that SQLite FTS5's
  /// unicode61 tokenizer can match Chinese without a custom tokenizer.
  static String toSearchText(String input) {
    final buffer = StringBuffer();
    final run = StringBuffer();

    void flushRun() {
      final value = run.toString();
      if (value.isEmpty) return;
      if (value.length == 1) {
        buffer.write('$value ');
      } else {
        for (var i = 0; i < value.length - 1; i++) {
          buffer
            ..write(value.substring(i, i + 2))
            ..write(' ');
        }
      }
      run.clear();
    }

    for (final rune in input.runes) {
      final char = String.fromCharCode(rune);
      if (_cjk.hasMatch(char)) {
        run.write(char);
      } else {
        flushRun();
        if (RegExp(r'[A-Za-z0-9_]').hasMatch(char)) {
          buffer.write(char.toLowerCase());
        } else {
          buffer.write(' ');
        }
      }
    }
    flushRun();
    return buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static List<String> searchTerms(String input) {
    final terms = <String>{};
    for (final word in input.split(
      RegExp(
        r'[\s,，。！？、；：""'
        '（）()\[\]【】]+',
      ),
    )) {
      final value = word.trim();
      if (value.length < 2) continue;
      terms.add(value);
      if (containsCjk(value) && value.length > 3) {
        for (var i = 0; i < value.length - 1; i++) {
          terms.add(value.substring(i, i + 2));
        }
      }
    }
    return terms.toList();
  }

  /// Function words that carry no topic. Shared by the note search box, the
  /// chunk FTS query and [topicTerms] so "周报怎么写" does not match every note
  /// through "怎么".
  static const Set<String> searchStopwords = {
    '什么',
    '怎么',
    '怎样',
    '么样',
    '时候',
    '现在',
    '我们',
    '你们',
    '他们',
    '这个',
    '那个',
    '可以',
    '就是',
    '不是',
    '是什',
    '么意',
    '意思',
    '一下',
    '为什',
    '如果',
    '但是',
    '因为',
    '所以',
    '已经',
    '还是',
    '这样',
    '那样',
    '之后',
    '之前',
    '的话',
    '一个',
    '没有',
    '知道',
    '觉得',
    '请问',
    '帮我',
    '我的',
    '需要',
    '应该',
    '哪个',
    '哪些',
    '多少',
    '为什么',
    '如何',
    '是否',
    '以及',
    '或者',
    '而且',
    '然后',
    '其实',
    '可能',
    '一定',
    '非常',
    '比较',
    '有点',
    '不会',
    '不能',
  };

  /// Query terms with function words removed, preserving the original order.
  /// Cross-word bigrams ("报怎") survive on purpose: they are rare, so they do
  /// not cause false matches, and dropping them would need a segmenter.
  static List<String> topicTerms(String input, {int max = 6}) {
    return searchTerms(
      input,
    ).where((term) => !searchStopwords.contains(term)).take(max).toList();
  }

  static String sha256Hex(String input) =>
      crypto.sha256.convert(utf8.encode(input)).toString();

  static String fingerprint(Iterable<String> parts) =>
      sha256Hex(parts.join('\u0000'));

  static String slug(String input, {int maxLength = 48}) {
    final value = input
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\u4e00-\u9fff]+'), '-')
        .replaceAll(RegExp(r'-+'), '-')
        .replaceAll(RegExp(r'^-|-$'), '');
    return value.length <= maxLength ? value : value.substring(0, maxLength);
  }

  static String intToAlpha(int value) {
    const alphabet = 'abcdefghijklmnopqrstuvwxyz';
    final buffer = StringBuffer();
    var n = value.abs();
    do {
      buffer.write(alphabet[n % 26]);
      n = n ~/ 26;
    } while (n > 0);
    return buffer.toString();
  }

  static double similarity(String a, String b) {
    final left = toSearchText(a).split(' ').toSet();
    final right = toSearchText(b).split(' ').toSet();
    if (left.isEmpty || right.isEmpty) return 0;
    final intersection = left.intersection(right).length;
    return intersection / math.max(left.length, right.length);
  }
}
