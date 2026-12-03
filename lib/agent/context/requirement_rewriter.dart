// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../../ai/ai_client.dart';
import '../../domain/conversation.dart';
import '../../domain/note.dart';
import '../harness/agent_types.dart';
import '../prompts/agent_prompts.dart';

/// Rewrites the raw user message into a stable requirement contract. This is
/// the harness's defence against intent drift in long runs.
class RequirementRewriter {
  RequirementRewriter({required this.client});

  final AiClient? Function() client;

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
      final spec = RequirementSpec.fromJson(result);
      if (spec.goal.trim().isEmpty) {
        return _fallback(trimmed);
      }
      if (spec.needsClarification && spec.clarifyingQuestions.isEmpty) {
        return RequirementSpec(
          goal: spec.goal,
          rewrittenQuery: spec.rewrittenQuery.isEmpty
              ? trimmed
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
      return spec;
    } catch (_) {
      return _fallback(trimmed);
    }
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
