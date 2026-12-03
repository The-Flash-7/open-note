// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../../ai/ai_client.dart';
import '../../ai/models.dart';
import '../../core/cancellation.dart';
import '../../core/logger.dart';
import '../../core/text_tools.dart';
import '../harness/agent_types.dart';
import '../prompts/agent_prompts.dart';

/// Fidelity-preserving compaction. The model summarises only the middle of the
/// transcript; pinned requirements and recent turns are never summarised away.
class ContextCompactor {
  ContextCompactor({required this.client});

  final AiClient? Function() client;

  Future<String> compact({
    required List<AiMessage> messages,
    required RequirementSpec requirement,
    CancellationToken? cancellationToken,
    String? previousSummary,
    int perMessageChars = 600,
    int maxTranscriptTokens = 24000,
  }) async {
    final transcript = StringBuffer();
    for (final message in messages) {
      final label = switch (message.role) {
        AiRole.system => '系统',
        AiRole.user => '用户',
        AiRole.assistant => '助手',
        AiRole.tool => '工具结果',
      };
      final content = _normalise(message.content, perMessageChars);
      if (content.isEmpty && message.toolCalls.isEmpty) continue;
      transcript.writeln('[$label] $content');
      if (message.toolCalls.isNotEmpty) {
        transcript.writeln(
          '（调用工具：${message.toolCalls.map((c) => c.name).join(', ')}）',
        );
      }
    }

    final ai = client();
    if (ai != null) {
      // Ask for the budget the model really has. A small fixed value (the old
      // 2000) is spent on reasoning first on a reasoning endpoint, which cut the
      // forced tool call mid-JSON; every compaction then fell back to
      // _heuristic — the transcript shrank, but the summary had lost every
      // decision and fact the assistant had produced.
      final model = ai.config.fastModel ?? ai.config.defaultModel;
      final budget = ai.config.maxOutputFor(model);
      try {
        final result = await ai.extractStructured(
          systemPrompt: AgentPrompts.compactionSystem,
          userPrompt:
              '''
## 固定的需求契约（不得丢失）
${requirement.toPromptBlock()}
${previousSummary == null || previousSummary.trim().isEmpty ? '' : '''
## 之前的摘要（必须合并进新摘要，事实、约束与结论不得丢失）
${previousSummary.trim()}
'''}
## 待压缩的对话
${messages.isEmpty ? '（没有新的对话。只需把上面的摘要改写得更紧凑：保留全部约束、事实、决定与结论，不要新增或删减信息。）' : TextTools.truncateByTokens(transcript.toString(), maxTranscriptTokens)}
''',
          toolName: 'submit_context_summary',
          toolDescription: '提交保真压缩后的上下文摘要',
          schema: AgentPrompts.compactionSchema,
          temperature: 0.1,
          maxOutputTokens: budget,
          cancellationToken: cancellationToken,
        );
        if (result != null) {
          final formatted = _formatSummary(result, requirement);
          // A forced tool call can come back with empty arguments — the shell
          // below would then be persisted as "the whole conversation", so the
          // messages would be covered by nothing. Only accept a summary that
          // actually carries content.
          if (isUsableSummary(formatted)) return formatted;
          AppLogger.instance.warn(
            'compaction',
            'structured summary carried no content; using heuristic',
            data: {'messages': messages.length, 'maxOutputTokens': budget},
          );
        } else {
          AppLogger.instance.warn(
            'compaction',
            'structured summary returned nothing (truncated or refused); '
                'using heuristic',
            data: {'messages': messages.length, 'maxOutputTokens': budget},
          );
        }
      } catch (error, stackTrace) {
        AppLogger.instance.warn(
          'compaction',
          'structured summary failed; using heuristic',
          error: error,
          stackTrace: stackTrace,
          data: {'messages': messages.length, 'maxOutputTokens': budget},
        );
      }
    }
    // Condensing existing summaries must never destroy them: an empty
    // transcript with a previous summary means "make this shorter".
    final previous = previousSummary?.trim();
    if (messages.isEmpty && previous != null && previous.isNotEmpty) {
      return previous;
    }
    return _heuristic(messages, requirement);
  }

  String _formatSummary(
    Map<String, dynamic> json,
    RequirementSpec requirement,
  ) {
    final buffer = StringBuffer();
    buffer.writeln('<context_summary>');
    buffer.writeln('会话摘要：${(json['summary'] ?? '').toString()}');
    void list(String key, String label) {
      final values = json[key];
      if (values is List && values.isNotEmpty) {
        buffer.writeln('$label：');
        for (final value in values) {
          buffer.writeln('- $value');
        }
      }
    }

    list('decisions', '已做出的决定');
    list('facts', '关键事实');
    final constraints = <String>{
      ...requirement.constraints,
      if (json['constraints'] is List)
        ...(json['constraints'] as List).map((e) => e.toString()),
    };
    if (constraints.isNotEmpty) {
      buffer.writeln('不可丢失的约束（逐字）：');
      for (final value in constraints) {
        buffer.writeln('- $value');
      }
    }
    list('openQuestions', '未决问题');
    list('citations', '引用来源');
    buffer.writeln('</context_summary>');
    return buffer.toString().trim();
  }

  String _heuristic(List<AiMessage> messages, RequirementSpec requirement) {
    final buffer = StringBuffer()
      ..writeln('<context_summary>')
      ..writeln('目标：${requirement.goal}');
    final constraints = requirement.constraints;
    if (constraints.isNotEmpty) {
      buffer.writeln('约束：');
      for (final value in constraints) {
        buffer.writeln('- $value');
      }
    }
    final userMessages = messages
        .where((m) => m.role == AiRole.user)
        .map((m) => TextTools.truncate(m.content, 240))
        .where((m) => m.isNotEmpty)
        .toList();
    if (userMessages.isNotEmpty) {
      buffer.writeln('用户要点：');
      for (final message in userMessages.take(8)) {
        buffer.writeln('- $message');
      }
    }
    buffer.writeln('</context_summary>');
    return buffer.toString().trim();
  }

  String _normalise(String content, int maxChars) {
    final normalised = TextTools.normalizeWhitespace(content);
    return TextTools.truncate(normalised, maxChars);
  }
}

/// Whether [text] is a summary that says anything at all.
///
/// The structured call is forced, so a model that ignores the schema can return
/// empty arguments; formatting that yields the bare `<context_summary>` shell.
/// Persisting it would mark a whole range of messages as covered by nothing, so
/// every write path checks the body first.
bool isUsableSummary(String text, {int minChars = 12}) {
  var body = text;
  for (final pattern in _summaryScaffolding) {
    body = body.replaceAll(pattern, ' ');
  }
  return body.replaceAll(RegExp(r'\s'), '').length >= minChars;
}

final _summaryScaffolding = [
  RegExp(r'</?context_summary>'),
  RegExp(r'(会话摘要|已做出的决定|关键事实|不可丢失的约束（逐字）|未决问题|引用来源)[：:]'),
  RegExp(r'^\s*[-*]\s*', multiLine: true),
];
