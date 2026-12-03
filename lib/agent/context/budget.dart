// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../../ai/models.dart';
import '../../core/text_tools.dart';

class TokenEstimator {
  const TokenEstimator();

  int estimateText(String text) => TextTools.estimateTokens(text);

  int estimateMessages(Iterable<({String role, String content})> messages) {
    var total = 0;
    for (final message in messages) {
      total += estimateText(message.content) + 8;
    }
    return total;
  }
}

class RunBudget {
  RunBudget({
    required this.maxTurns,
    required this.tokenBudget,
    required this.deadline,
    int contextWindow = 128000,
    int maxOutputTokens = 8192,
  }) : contextWindow = contextWindow,
       maxOutputTokens = maxOutputTokens;

  final int maxTurns;
  final int tokenBudget;
  final DateTime deadline;
  final int contextWindow;
  final int maxOutputTokens;

  int usedPromptTokens = 0;
  int usedCompletionTokens = 0;
  int turns = 0;
  int toolCalls = 0;

  int get usedTokens => usedPromptTokens + usedCompletionTokens;
  int get remainingTokens => (tokenBudget - usedTokens).clamp(0, tokenBudget);
  int get remainingTurns => (maxTurns - turns).clamp(0, maxTurns);
  bool get isTokenExhausted => usedTokens >= tokenBudget;
  bool get isTurnExhausted => turns >= maxTurns;
  bool get isDeadlineExceeded => DateTime.now().isAfter(deadline);
  bool get isExhausted =>
      isTokenExhausted || isTurnExhausted || isDeadlineExceeded;

  int get availableContext =>
      (contextWindow - maxOutputTokens - 2048).clamp(4096, contextWindow);

  void recordUsage(AiUsage usage) {
    usedPromptTokens += usage.promptTokens;
    usedCompletionTokens += usage.completionTokens;
  }

  void nextTurn() => turns++;

  Map<String, Object?> toJson() => {
    'maxTurns': maxTurns,
    'tokenBudget': tokenBudget,
    'usedPromptTokens': usedPromptTokens,
    'usedCompletionTokens': usedCompletionTokens,
    'turns': turns,
    'toolCalls': toolCalls,
  };
}
