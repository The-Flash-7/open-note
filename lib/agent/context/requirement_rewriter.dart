// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import '../../ai/ai_client.dart';
import '../../domain/conversation.dart';
import '../../domain/note.dart';
import '../harness/agent_types.dart';
import '../prompts/agent_prompts.dart';

/// The result of the lightweight route used for a new conversation's first
/// message. Chat has a finished [reply]; task carries the requirement that the
/// normal Agent flow would otherwise request separately.
class FirstTurnDecision {
  const FirstTurnDecision.chat(this.reply) : requirement = null;
  const FirstTurnDecision.task(this.requirement) : reply = null;

  final String? reply;
  final RequirementSpec? requirement;

  bool get isChat => reply != null;
}

/// Rewrites the raw user message into a stable requirement contract. This is
/// the harness's defence against intent drift in long runs.
class RequirementRewriter {
  RequirementRewriter({required this.client});

  final AiClient? Function() client;

  /// Routes the first message of a new conversation. This intentionally
  /// replaces the normal requirement call: a task response already contains
  /// its requirement, and a chat response can be shown without entering
  /// retrieval, the tool catalogue, or the main Agent loop.
  Future<FirstTurnDecision?> rewriteFirstTurn({
    required String userMessage,
    required String profilePrompt,
    required String customInstructions,
    required String memoryBlock,
  }) async {
    final trimmed = userMessage.trim();
    if (trimmed.isEmpty) return null;
    final ai = client();
    if (ai == null) return null;
    try {
      final result = await ai.extractStructured(
        systemPrompt: AgentPrompts.firstTurnRouterSystem(
          profilePrompt: profilePrompt,
          customInstructions: customInstructions,
        ),
        userPrompt:
            '''
## 已知长期偏好（仅用于称呼与语气，不是本轮任务）
${memoryBlock.trim().isEmpty ? '（无）' : memoryBlock.trim()}

## 用户本轮消息
$trimmed
''',
        toolName: 'submit_first_turn_decision',
        toolDescription: '提交新会话首轮判断：闲聊直接回复，任务返回需求契约',
        schema: AgentPrompts.firstTurnDecisionSchema,
        temperature: 0.3,
        maxOutputTokens: 1600,
      );
      if (result == null) return null;
      final intent = result['intent']?.toString();
      if (intent == 'chat') {
        final reply = (result['reply'] ?? '').toString().trim();
        return reply.isEmpty ? null : FirstTurnDecision.chat(reply);
      }
      if (intent != 'task') return null;
      final rawRequirement = result['requirement'];
      if (rawRequirement is! Map) return null;
      final requirement = _normaliseRequirement(
        RequirementSpec.fromJson(
          rawRequirement.map<String, Object?>(
            (key, value) => MapEntry(key.toString(), value),
          ),
        ),
        trimmed,
      );
      return requirement == null ? null : FirstTurnDecision.task(requirement);
    } catch (_) {
      // Routing is an optimization, never a prerequisite for answering. The
      // harness falls back to the normal requirement path when this is null.
      return null;
    }
  }

  Future<RequirementSpec> rewrite({
    required String userMessage,
    required List<ChatMessage> history,
    Note? currentNote,
    String profilePrompt = '',
    String memoryBlock = '',
  }) async {
    final trimmed = userMessage.trim();
    if (trimmed.isEmpty || _isTrivial(trimmed)) {
      return _fallback(trimmed);
    }

    final ai = client();
    if (ai == null) return _fallback(trimmed);

    final context = StringBuffer();
    for (final message in history.reversed.take(8).toList().reversed) {
      final label = switch (message.role) {
        MessageRole.user => '用户',
        MessageRole.assistant => '助手',
        MessageRole.tool => '工具',
        MessageRole.system => '系统',
      };
      final content = message.content.trim();
      if (content.isEmpty) continue;
      context.writeln(
        '$label: ${content.length > 1200 ? content.substring(0, 1200) : content}',
      );
    }
    if (currentNote != null) {
      context.writeln('当前笔记：《${currentNote.title}》');
      context.writeln(
        currentNote.plainText.length > 1500
            ? currentNote.plainText.substring(0, 1500)
            : currentNote.plainText,
      );
    }

    try {
      final result = await ai.extractStructured(
        systemPrompt: AgentPrompts.requirementSystem,
        userPrompt:
            '''
$profilePrompt

## 最近对话
${context.toString().trim().isEmpty ? '（无）' : context.toString().trim()}

## 已知长期记忆
${memoryBlock.trim().isEmpty ? '（无）' : memoryBlock.trim()}

## 用户最新消息
$trimmed
''',
        toolName: 'submit_requirement',
        toolDescription: '提交对用户需求的结构化理解',
        schema: AgentPrompts.requirementSchema,
        temperature: 0.1,
        maxOutputTokens: 1200,
      );
      if (result == null) return _fallback(trimmed);
      final spec = _normaliseRequirement(
        RequirementSpec.fromJson(result),
        trimmed,
      );
      return spec ?? _fallback(trimmed);
    } catch (_) {
      return _fallback(trimmed);
    }
  }

  RequirementSpec? _normaliseRequirement(RequirementSpec spec, String message) {
    if (spec.goal.trim().isEmpty) return null;
    if (!spec.needsClarification || spec.clarifyingQuestions.isNotEmpty) {
      return spec;
    }
    return RequirementSpec(
      goal: spec.goal,
      rewrittenQuery: spec.rewrittenQuery.isEmpty
          ? message
          : spec.rewrittenQuery,
      deliverables: spec.deliverables,
      constraints: spec.constraints,
      entities: spec.entities,
      language: spec.language,
      needsClarification: false,
      clarifyingQuestions: const [],
      risk: spec.risk,
      suggestedTools: spec.suggestedTools,
      assumptions: spec.assumptions,
    );
  }

  RequirementSpec _fallback(String message) {
    return RequirementSpec(
      goal: message,
      rewrittenQuery: message,
      language: _detectLanguage(message),
      needsClarification: false,
      risk: 'low',
    );
  }

  bool _isTrivial(String message) {
    if (message.length > 12) return false;
    return RegExp(
      r'^(你好|您好|hi|hello|嗨|在吗|谢谢|多谢|好的|ok|嗯|早上好|晚上好)[!！。.\s]*$',
      caseSensitive: false,
    ).hasMatch(message);
  }

  String _detectLanguage(String text) {
    if (RegExp(r'[\u4E00-\u9FFF]').hasMatch(text)) return 'zh';
    if (RegExp(r'[А-Яа-я]').hasMatch(text)) return 'ru';
    return 'en';
  }
}
