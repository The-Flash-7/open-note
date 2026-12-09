// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import '../../ai/ai_client.dart';
import '../../core/json.dart';
import '../../core/text_tools.dart';
import '../../domain/app_settings.dart';
import '../../domain/conversation.dart';
import '../../domain/memory.dart';
import '../prompts/agent_prompts.dart';
import 'memory_service.dart';

/// Extracts durable memories after a turn. Writes go through [MemoryService]
/// so they are deduplicated and merged with existing knowledge.
class MemoryCurator {
  MemoryCurator({
    required this.client,
    required this.memory,
    required this.settings,
  });

  final AiClient? Function() client;
  final MemoryService memory;
  final AppSettings Function() settings;

  Future<List<Memory>> curate({
    required List<ChatMessage> messages,
    required String userMessage,
    required String assistantText,
    String? conversationId,
  }) async {
    final candidates = await extractCandidates(
      messages: messages,
      userMessage: userMessage,
      assistantText: assistantText,
    );
    if (candidates.isEmpty) return [];
    return memory.remember(candidates, sourceConversationId: conversationId);
  }

  /// Extracts durable memory candidates without writing them. Used when the
  /// user has chosen "confirm before write".
  Future<List<MemoryCandidate>> extractCandidates({
    required List<ChatMessage> messages,
    required String userMessage,
    required String assistantText,
  }) async {
    final config = settings();
    if (!config.memoryEnabled || config.memoryWriteMode == 'off') return [];
    if (!_substantive(userMessage, messages)) return [];
    final ai = client();
    if (ai == null) return [];

    final transcript = StringBuffer();
    for (final message in messages.reversed.take(24).toList().reversed) {
      if (message.role == MessageRole.tool) continue;
      final content = message.content.trim();
      if (content.isEmpty) continue;
      final label = message.isUser ? '用户' : '助手';
      transcript.writeln('$label：${TextTools.truncate(content, 1600)}');
    }
    transcript
      ..writeln('用户：${TextTools.truncate(userMessage, 1200)}')
      ..writeln('助手：${TextTools.truncate(assistantText, 1600)}');

    // Showing the existing store is what stops the extractor from re-writing
    // "call me 哥哥" / "answer in one sentence" every few sessions: it can only
    // merge into what it can see. The list is ordered by current relevance so
    // the block stays cheap.
    final existing = await memory.promptCandidates();
    final knownIds = {for (final memory in existing) memory.id};
    if (existing.isNotEmpty) {
      transcript.writeln('\n已有记忆（id｜类型｜标题：内容摘要）：');
      for (final memory in existing) {
        transcript.writeln(
          '- ${memory.id}｜${memory.kind.name}｜${memory.title}：'
          '${TextTools.truncate(memory.content, 80)}',
        );
      }
    }

    try {
      final result = await ai.extractStructured(
        systemPrompt: AgentPrompts.memorySystem,
        userPrompt: transcript.toString(),
        toolName: 'submit_memories',
        toolDescription: '提交值得长期保留的记忆',
        schema: AgentPrompts.memorySchema,
        temperature: 0.1,
        maxOutputTokens: 1200,
      );
      if (result == null) return [];
      final list = Json.asList(result['memories']);
      final candidates = <MemoryCandidate>[];
      for (final raw in list.whereType<Map>()) {
        final item = Json.asMap(raw);
        final title = (item['title'] ?? '').toString().trim();
        final content = (item['content'] ?? '').toString().trim();
        if (title.isEmpty || content.isEmpty) continue;
        final confidence = (Json.asDouble(item['confidence']) ?? 0.6)
            .clamp(0.0, 1.0)
            .toDouble();
        if (confidence < 0.55) continue;
        final days = Json.asInt(item['expiresInDays']);
        final mergeInto = (item['mergeIntoId'] ?? '').toString().trim();
        candidates.add(
          MemoryCandidate(
            layer: _layer((item['layer'] ?? 'semantic').toString()),
            kind: _kind((item['kind'] ?? 'fact').toString()),
            title: TextTools.truncate(title, 40),
            content: TextTools.truncate(content, 240),
            tags: Json.asList(item['tags']).map((e) => e.toString()).toList(),
            confidence: confidence,
            importance: (Json.asDouble(item['importance']) ?? 0.55)
                .clamp(0.0, 1.0)
                .toDouble(),
            expiresAt: days == null
                ? null
                : DateTime.now().add(Duration(days: days)),
            reason: '自动整理',
            // Only ids from the digest are trusted: a hallucinated id would
            // otherwise update an unrelated memory.
            mergeIntoId: knownIds.contains(mergeInto) ? mergeInto : null,
          ),
        );
        if (candidates.length >= 8) break;
      }
      return candidates;
    } catch (_) {
      return [];
    }
  }

  bool _substantive(String userMessage, List<ChatMessage> messages) {
    if (RegExp(r'记住|以后|每次|习惯|喜欢|不喜欢|偏好|我的|我是|项目|客户|规则').hasMatch(userMessage)) {
      return true;
    }
    final assistantMessages = messages
        .where((m) => m.role == MessageRole.assistant)
        .length;
    return assistantMessages >= 2 && userMessage.length >= 12;
  }

  MemoryLayer _layer(String value) => switch (value) {
    'procedural' => MemoryLayer.procedural,
    'episodic' => MemoryLayer.episodic,
    _ => MemoryLayer.semantic,
  };

  MemoryKind _kind(String value) {
    for (final kind in MemoryKind.values) {
      if (kind.name == value) return kind;
    }
    return MemoryKind.fact;
  }
}

/// Turns failures and tool-heavy runs into procedural lessons. This is the
/// auditable self-learning loop; it never edits code or prompts automatically.
class ReflectionService {
  ReflectionService({
    required this.client,
    required this.memory,
    required this.settings,
  });

  final AiClient? Function() client;
  final MemoryService memory;
  final AppSettings Function() settings;

  Future<List<Memory>> reflect({
    required String goal,
    required String outcome,
    required List<String> toolSummary,
    required bool hadError,
    String? conversationId,
  }) async {
    if (!settings().memoryEnabled) return [];
    if (!hadError && toolSummary.length < 2) return [];
    final ai = client();
    if (ai == null) return [];

    try {
      final result = await ai.extractStructured(
        systemPrompt: AgentPrompts.reflectionSystem,
        userPrompt:
            '''
目标：$goal
结果：${TextTools.truncate(outcome, 3000)}
工具调用：
${toolSummary.map((e) => '- $e').join('\n')}
${hadError ? '\n注意：本次运行出现了错误，请总结如何避免。' : ''}
''',
        toolName: 'submit_lessons',
        toolDescription: '提交可复用的经验教训',
        schema: AgentPrompts.reflectionSchema,
        temperature: 0.2,
        maxOutputTokens: 800,
      );
      if (result == null) return [];
      final candidates = <MemoryCandidate>[];
      for (final raw in Json.asList(result['lessons']).whereType<Map>()) {
        final item = Json.asMap(raw);
        final title = (item['title'] ?? '').toString();
        final content = (item['content'] ?? '').toString();
        if (title.isEmpty || content.isEmpty) continue;
        candidates.add(
          MemoryCandidate(
            layer: MemoryLayer.procedural,
            kind: MemoryKind.lesson,
            title: TextTools.truncate(title, 40),
            content: TextTools.truncate(
              '${content.trim()}${item['trigger'] == null ? '' : '\n触发：${item['trigger']}'}',
              300,
            ),
            tags: const ['经验', '自动复盘'],
            confidence: (Json.asDouble(item['confidence']) ?? 0.55)
                .clamp(0.0, 1.0)
                .toDouble(),
            importance: 0.6,
            reason: '运行复盘',
          ),
        );
      }
      if (candidates.isEmpty) return [];
      return memory.remember(candidates, sourceConversationId: conversationId);
    } catch (_) {
      return [];
    }
  }
}
