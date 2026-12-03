// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:convert';

import '../../ai/models.dart';
import 'budget.dart';

/// How much of one request could have been served by a prefix cache.
///
/// Providers bill cache hits at a fraction of the prompt price but do not all
/// report the hit count back (DeepSeek's compatible endpoint in particular
/// returns nothing usable here), so we measure the thing we actually control:
/// the length of the byte-identical prefix shared with the previous request of
/// the same conversation. It is an upper bound on a real cache hit and a
/// lower bound on the saving, but it moves exactly when a prompt change moves.
class PromptReuse {
  const PromptReuse({
    required this.promptTokens,
    required this.reusedTokens,
    required this.stableTokens,
    this.toolTokens = 0,
    this.headTokens = 0,
    this.measured = false,
  });

  static const none = PromptReuse(
    promptTokens: 0,
    reusedTokens: 0,
    stableTokens: 0,
  );

  /// Whether there was a previous request of the same conversation to compare
  /// against. The first run of a conversation cannot have a hit rate at all:
  /// reporting 0% for it made the meter look broken on every new chat.
  final bool measured;

  /// Estimated size of the whole request (tool definitions + messages).
  final int promptTokens;

  /// Estimated size of the prefix shared with the previous request.
  final int reusedTokens;

  /// Estimated size of the part that never changes between runs: the tool
  /// definitions plus the stable head of the system message.
  final int stableTokens;

  /// How much of [stableTokens] is tool definitions. They are charged again on
  /// every miss, so they bound the win from prompt reordering on their own.
  final int toolTokens;

  /// Estimated size of the stable head of the system message alone.
  final int headTokens;

  double get ratio => promptTokens == 0 ? 0 : reusedTokens / promptTokens;

  Map<String, Object?> toJson() => {
    'prompt': promptTokens,
    'reuse': reusedTokens,
    'stable': stableTokens,
    'tools': toolTokens,
    'head': headTokens,
    'ratio': double.parse(ratio.toStringAsFixed(3)),
    'measured': measured,
  };

  @override
  String toString() =>
      'prompt≈$promptTokens reuse≈$reusedTokens '
      '(${(ratio * 100).toStringAsFixed(1)}%) stable≈$stableTokens '
      '(tools≈$toolTokens head≈$headTokens)';
}

/// Keeps the last serialised request per conversation so the next request can
/// be compared against it, prefix byte by byte.
///
/// Requests are compared as the provider serialises them: tool definitions
/// first, then the system message, then the transcript. That ordering is what
/// decides whether a change near the top of the prompt costs one cached block
/// or the whole history.
class PromptReuseTracker {
  PromptReuseTracker({this.estimator = const TokenEstimator()});

  final TokenEstimator estimator;

  /// Only the conversations that were used recently are worth keeping; the
  /// strings are whole prompts (tens of kilobytes each).
  static const int _maxConversations = 6;

  final Map<String, String> _lastPrompt = {};

  PromptReuse measure({
    required String conversationId,
    required List<AiToolDefinition> tools,
    required String systemPrompt,
    required String stablePrompt,
    required List<AiMessage> messages,
  }) {
    final toolsText = tools
        .map((tool) => jsonEncode(tool.toOpenAiJson()))
        .join('\n');
    final buffer = StringBuffer()
      ..write(toolsText)
      ..write('\u0000')
      ..write(systemPrompt)
      ..write('\u0000');
    for (final message in messages) {
      buffer
        ..write(jsonEncode(message.toOpenAiJson()))
        ..write('\n');
    }
    final prompt = buffer.toString();

    final previous = _lastPrompt.remove(conversationId);
    final measured = previous != null && previous.isNotEmpty;
    _lastPrompt[conversationId] = prompt;
    while (_lastPrompt.length > _maxConversations) {
      _lastPrompt.remove(_lastPrompt.keys.first);
    }

    var shared = 0;
    if (previous != null && previous.isNotEmpty) {
      final limit = previous.length < prompt.length
          ? previous.length
          : prompt.length;
      while (shared < limit &&
          previous.codeUnitAt(shared) == prompt.codeUnitAt(shared)) {
        shared++;
      }
    }

    final toolTokens = estimator.estimateText(toolsText);
    final headTokens = estimator.estimateText(stablePrompt);
    return PromptReuse(
      promptTokens: estimator.estimateText(prompt),
      reusedTokens: shared == 0
          ? 0
          : estimator.estimateText(prompt.substring(0, shared)),
      stableTokens: toolTokens + headTokens,
      toolTokens: toolTokens,
      headTokens: headTokens,
      measured: measured,
    );
  }

  void reset() => _lastPrompt.clear();
}
