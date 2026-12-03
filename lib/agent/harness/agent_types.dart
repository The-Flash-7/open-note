// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../../ai/models.dart';
import '../../core/cancellation.dart';
import '../../domain/conversation.dart';
import '../../domain/memory.dart';
import '../../domain/tool_call.dart';
import '../ask/ask_policy.dart';
import '../tools/tool.dart';

enum AgentMode { ask, agent, plan }

class AgentRunRequest {
  const AgentRunRequest({
    required this.conversationId,
    required this.userMessage,
    this.noteId,
    this.mode = AgentMode.agent,
    this.profileId,
    this.model,
    this.maxTurns,
    this.tokenBudget,
    this.approvalMode,
    this.attachments = const [],
    this.skills = const [],
    this.metadata = const {},
    this.grounding = AskGrounding.notesFirst,
    this.directive,
    this.cancellationToken,
    this.approvalHandler,
    this.isSubAgent = false,
  });

  final String conversationId;
  final String userMessage;
  final String? noteId;
  final AgentMode mode;
  final String? profileId;
  final String? model;
  final int? maxTurns;
  final int? tokenBudget;
  final String? approvalMode;
  final List<String> attachments;

  /// Skills the user attached to this turn from the composer.
  ///
  /// They travel as a directive in the system prompt instead of being spliced
  /// into the user's own words: the transcript must show exactly what was
  /// typed, while the model still learns that the body has to be loaded with
  /// `skill_view` before it answers.
  final List<String> skills;
  final Map<String, Object?> metadata;

  /// 问答 mode's source policy. Ignored by Agent and plan runs.
  final AskGrounding grounding;

  /// A system-side instruction attached to this turn for a UI action such as
  /// "考考我". The transcript still shows only what the user clicked; the
  /// model sees the detailed instruction in its context block.
  final String? directive;
  final CancellationToken? cancellationToken;
  final ApprovalHandler? approvalHandler;
  final bool isSubAgent;
}

enum AgentStopReason {
  complete,
  clarification,
  maxTurns,
  tokenBudget,
  cancelled,
  error,
}

class AgentRunResult {
  const AgentRunResult({
    required this.runId,
    required this.conversationId,
    required this.userMessageId,
    required this.assistantMessageId,
    required this.text,
    this.thinking = '',
    this.citations = const [],
    this.toolCalls = const [],
    this.usage = const AiUsage(),
    this.turns = 0,
    this.stopReason = AgentStopReason.complete,
    this.error,
    this.requirement,
    this.artifacts = const [],
    this.duration = Duration.zero,
  });

  final String runId;
  final String conversationId;
  final String userMessageId;
  final String assistantMessageId;
  final String text;
  final String thinking;
  final List<Citation> citations;
  final List<ToolCall> toolCalls;
  final AiUsage usage;
  final int turns;
  final AgentStopReason stopReason;
  final String? error;
  final RequirementSpec? requirement;
  final List<Object?> artifacts;
  final Duration duration;

  bool get isSuccess =>
      stopReason == AgentStopReason.complete ||
      stopReason == AgentStopReason.clarification ||
      (stopReason == AgentStopReason.maxTurns && text.trim().isNotEmpty);
}

class RequirementSpec {
  const RequirementSpec({
    required this.goal,
    required this.rewrittenQuery,
    this.deliverables = const [],
    this.constraints = const [],
    this.entities = const [],
    this.language = 'zh',
    this.needsClarification = false,
    this.clarifyingQuestions = const [],
    this.risk = 'low',
    this.suggestedTools = const [],
    this.assumptions = const [],
  });

  final String goal;
  final String rewrittenQuery;
  final List<String> deliverables;
  final List<String> constraints;
  final List<RequirementEntity> entities;
  final String language;
  final bool needsClarification;
  final List<String> clarifyingQuestions;
  final String risk;
  final List<String> suggestedTools;
  final List<String> assumptions;

  String toPromptBlock() {
    final buffer = StringBuffer()
      ..writeln('<requirement>')
      ..writeln('目标：$goal')
      ..writeln('重写后的请求：$rewrittenQuery');
    if (deliverables.isNotEmpty) {
      buffer.writeln('交付物：');
      for (final item in deliverables) {
        buffer.writeln('- $item');
      }
    }
    if (constraints.isNotEmpty) {
      buffer.writeln('硬性约束（必须逐条满足）：');
      for (final item in constraints) {
        buffer.writeln('- $item');
      }
    }
    if (entities.isNotEmpty) {
      buffer.writeln(
        '关键实体：${entities.map((e) => '${e.type}:${e.value}').join('；')}',
      );
    }
    if (assumptions.isNotEmpty) {
      buffer.writeln('已采用的合理假设：');
      for (final item in assumptions) {
        buffer.writeln('- $item');
      }
    }
    buffer.writeln('回复语言：$language');
    buffer.writeln('</requirement>');
    return buffer.toString().trim();
  }

  Map<String, Object?> toJson() => {
    'goal': goal,
    'rewrittenQuery': rewrittenQuery,
    'deliverables': deliverables,
    'constraints': constraints,
    'entities': entities.map((e) => e.toJson()).toList(),
    'language': language,
    'needsClarification': needsClarification,
    'clarifyingQuestions': clarifyingQuestions,
    'risk': risk,
    'suggestedTools': suggestedTools,
    'assumptions': assumptions,
  };

  factory RequirementSpec.fromJson(Map<String, Object?> json) =>
      RequirementSpec(
        goal: (json['goal'] ?? '').toString(),
        rewrittenQuery: (json['rewrittenQuery'] ?? '').toString(),
        deliverables: _strings(json['deliverables']),
        constraints: _strings(json['constraints']),
        entities: (json['entities'] is List)
            ? (json['entities'] as List)
                  .whereType<Map>()
                  .map(
                    (e) => RequirementEntity.fromJson(
                      e.map((k, v) => MapEntry(k.toString(), v)),
                    ),
                  )
                  .toList()
            : const [],
        language: (json['language'] ?? 'zh').toString(),
        needsClarification: json['needsClarification'] == true,
        clarifyingQuestions: _strings(json['clarifyingQuestions']),
        risk: (json['risk'] ?? 'low').toString(),
        suggestedTools: _strings(json['suggestedTools']),
        assumptions: _strings(json['assumptions']),
      );

  static List<String> _strings(Object? value) {
    if (value is List) {
      return value.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
    }
    return const [];
  }
}

class RequirementEntity {
  const RequirementEntity({required this.type, required this.value, this.note});

  final String type;
  final String value;
  final String? note;

  Map<String, Object?> toJson() => {
    'type': type,
    'value': value,
    if (note != null) 'note': note,
  };

  factory RequirementEntity.fromJson(Map<String, Object?> json) =>
      RequirementEntity(
        type: (json['type'] ?? 'other').toString(),
        value: (json['value'] ?? '').toString(),
        note: json['note'] as String?,
      );
}

class ApprovalRequest {
  const ApprovalRequest({
    required this.id,
    required this.call,
    required this.tool,
    required this.reason,
    this.argumentsPreview = '',
  });

  final String id;
  final ToolCall call;
  final ToolDefinition tool;
  final String reason;
  final String argumentsPreview;
}

class ApprovalDecision {
  const ApprovalDecision({
    required this.approved,
    this.alwaysAllow = false,
    this.reason,
  });

  final bool approved;
  final bool alwaysAllow;
  final String? reason;

  static const deny = ApprovalDecision(approved: false);
}

typedef ApprovalHandler =
    Future<ApprovalDecision> Function(ApprovalRequest request);

sealed class AgentEvent {
  const AgentEvent();
}

class RunStarted extends AgentEvent {
  const RunStarted({
    required this.runId,
    required this.conversationId,
    required this.userMessage,
    required this.mode,
    required this.profileId,
  });

  final String runId;
  final String conversationId;
  final String userMessage;
  final AgentMode mode;
  final String profileId;
}

class RequirementReady extends AgentEvent {
  const RequirementReady(this.requirement);
  final RequirementSpec requirement;
}

/// The local evidence the harness is about to put in front of the model.
///
/// 问答 uses this to show the source shelf while the answer streams, instead
/// of waiting for the citation footer after the turn has finished.
class EvidenceRetrieved extends AgentEvent {
  const EvidenceRetrieved({
    required this.citations,
    required this.weakCount,
    required this.noteCount,
  });

  final List<Citation> citations;
  final int weakCount;
  final int noteCount;
}

class AssistantTurnStarted extends AgentEvent {
  const AssistantTurnStarted({required this.messageId, required this.turn});
  final String messageId;
  final int turn;
}

class ThinkingDelta extends AgentEvent {
  const ThinkingDelta(this.text);
  final String text;
}

class TextDelta extends AgentEvent {
  const TextDelta(this.text);
  final String text;
}

class ToolCallStarted extends AgentEvent {
  const ToolCallStarted({
    required this.call,
    required this.tool,
    this.turn = 0,
  });
  final ToolCall call;
  final ToolDefinition tool;
  final int turn;
}

class ToolCallFinished extends AgentEvent {
  const ToolCallFinished({
    required this.call,
    required this.tool,
    required this.result,
    this.approved = true,
    this.duration = Duration.zero,
  });

  final ToolCall call;
  final ToolDefinition tool;
  final ToolResult result;
  final bool approved;
  final Duration duration;
}

class ApprovalRequested extends AgentEvent {
  const ApprovalRequested(this.request);
  final ApprovalRequest request;
}

class ApprovalResolved extends AgentEvent {
  const ApprovalResolved({required this.requestId, required this.approved});
  final String requestId;
  final bool approved;
}

class UsageUpdated extends AgentEvent {
  const UsageUpdated({
    required this.usage,
    required this.promptTokens,
    required this.remainingTokens,
    required this.turn,
  });

  final AiUsage usage;
  final int promptTokens;
  final int remainingTokens;
  final int turn;
}

class ContextCompacted extends AgentEvent {
  const ContextCompacted({
    required this.summary,
    required this.messagesBefore,
    required this.messagesAfter,
  });

  final String summary;
  final int messagesBefore;
  final int messagesAfter;
}

class MemoryProposed extends AgentEvent {
  const MemoryProposed(this.candidates);
  final List<MemoryCandidate> candidates;
}

class MemoriesUpdated extends AgentEvent {
  const MemoriesUpdated(this.memories);
  final List<Memory> memories;
}

class DetectedEvent extends AgentEvent {
  const DetectedEvent({
    required this.kind,
    required this.title,
    this.detail,
    this.at,
    this.confidence = 0.6,
    this.sourceNoteId,
  });

  final String kind;
  final String title;
  final String? detail;
  final DateTime? at;
  final double confidence;
  final String? sourceNoteId;
}

class NoticeEvent extends AgentEvent {
  const NoticeEvent(this.message, {this.level = 'info'});
  final String message;
  final String level;
}

class RunFinished extends AgentEvent {
  const RunFinished(this.result);
  final AgentRunResult result;
}

class RunFailed extends AgentEvent {
  const RunFailed({required this.message, this.code = 'agent_error'});
  final String message;
  final String code;
}

class ChatMessageRef {
  const ChatMessageRef(this.conversationId, this.messageId);
  final String conversationId;
  final String messageId;
}

class AssistantMessageText {
  const AssistantMessageText(this.message);
  final ChatMessage message;
}
