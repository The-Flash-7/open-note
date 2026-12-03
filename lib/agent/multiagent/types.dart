// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../../ai/models.dart';
import '../../domain/tool_call.dart';

class SubAgentRequest {
  const SubAgentRequest({
    required this.agentId,
    required this.task,
    this.context,
    this.depth = 1,
  });

  final String agentId;
  final String task;
  final String? context;
  final int depth;
}

class SubAgentResult {
  const SubAgentResult({
    required this.agentId,
    required this.text,
    this.citations = const [],
    this.toolCalls = const [],
    this.usage = const AiUsage(),
    this.turns = 0,
    this.stopReason = 'complete',
    this.error,
  });

  final String agentId;
  final String text;
  final List<Citation> citations;
  final List<ToolCall> toolCalls;
  final AiUsage usage;
  final int turns;
  final String stopReason;
  final String? error;

  Map<String, Object?> toJson() => {
    'agentId': agentId,
    'text': text,
    'citations': citations.map((c) => c.toJson()).toList(),
    'toolCalls': toolCalls.map((c) => c.toJson()).toList(),
    'usage': usage.toJson(),
    'turns': turns,
    'stopReason': stopReason,
    if (error != null) 'error': error,
  };
}

typedef SubAgentRunner =
    Future<SubAgentResult> Function(SubAgentRequest request);
