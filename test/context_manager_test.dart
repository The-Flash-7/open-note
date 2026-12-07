// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/agent/context/budget.dart';
import 'package:open_note/agent/context/compactor.dart';
import 'package:open_note/agent/context/context_manager.dart';
import 'package:open_note/agent/context/prompt_reuse.dart';
import 'package:open_note/agent/harness/agent_types.dart';
import 'package:open_note/ai/models.dart';
import 'package:open_note/core/cancellation.dart';
import 'package:open_note/core/text_tools.dart';
import 'package:open_note/data/database/app_database.dart';
import 'package:open_note/data/database/conversation_dao.dart';
import 'package:open_note/domain/app_settings.dart';
import 'package:open_note/domain/conversation.dart';

void main() {
  group('context compaction', () {
    late Directory directory;
    late AppDatabase database;
    late ConversationDao conversations;
    late ContextManager manager;
    late String conversationId;

    // Small window so a handful of messages can push the transcript past the
    // fill limit without generating megabytes of test text.
    const window = 20000;
    const output = 2000;
    final budget = RunBudget(
      maxTurns: 6,
      tokenBudget: 90000,
      deadline: DateTime.now().add(const Duration(minutes: 5)),
      contextWindow: window,
      maxOutputTokens: output,
    );
    final available = budget.availableContext;
    final fillLimit = available * ContextManager.fillFactor;
    final messageText = '这是一段用于测试上下文压缩的长内容。' * 60;
    final perMessage = TextTools.estimateTokens(messageText) + 24;
    // Just enough messages to push the transcript past the fill limit.
    final overflowCount = (fillLimit / perMessage).ceil() + 2;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('opennote_ctx_');
      database = await AppDatabase.open(overridePath: directory.path);
      conversations = ConversationDao(database);
      manager = ContextManager(
        conversations: conversations,
        compactor: ContextCompactor(client: () => null),
        settings: () => const AppSettings(contextCompaction: true),
      );
      final conversation = await conversations.create(title: '长对话');
      conversationId = conversation.id;
    });

    tearDown(() async {
      await database.close();
      await directory.delete(recursive: true);
    });

    Future<void> addQuestion(String text) async {
      await conversations.append(
        ChatMessage(
          id: 'question-${DateTime.now().microsecondsSinceEpoch}',
          conversationId: conversationId,
          role: MessageRole.user,
          content: text,
          createdAt: DateTime.now(),
        ),
      );
    }

    Future<void> addMessages(int count) async {
      for (var i = 0; i < count; i++) {
        await conversations.append(
          ChatMessage(
            id: 'msg-${DateTime.now().microsecondsSinceEpoch}-$i',
            conversationId: conversationId,
            role: i.isEven ? MessageRole.user : MessageRole.assistant,
            content: messageText,
            createdAt: DateTime.now(),
          ),
        );
      }
    }

    Future<ContextBuildResult> build({
      String system = '你是 Cici。',
      String context = '',
      bool forceCompact = false,
    }) => manager.build(
      systemPrompt: system,
      conversationId: conversationId,
      requirement: const RequirementSpec(goal: '测试压缩', rewrittenQuery: '测试压缩'),
      budget: budget,
      forceCompact: forceCompact,
      contextBlock: context,
    );

    test('a transcript that fits is never summarised', () async {
      await addMessages(6);
      final result = await build();
      final stored = await conversations.summaries(conversationId);

      expect(result.compacted, isFalse);
      expect(stored, isEmpty);
      // System message + every message verbatim.
      expect(result.messages, hasLength(7));
      expect(
        result.messages.every(
          (m) => m.role.name != 'system' || m.content == '你是 Cici。',
        ),
        isTrue,
      );
    });

    test('overflow compacts once and keeps half the body verbatim', () async {
      await addMessages(overflowCount);
      final result = await build();
      final stored = await conversations.summaries(conversationId);

      expect(result.compacted, isTrue);
      expect(stored, hasLength(1));
      expect(stored.single.seqEnd, greaterThan(0));
      expect(result.summary, stored.single.content);

      // system + one summary system message + the recent tail.
      expect(result.messages.first.role.name, 'system');
      expect(result.messages[1].content, contains('保真摘要'));
      expect(result.messages.length, lessThan(overflowCount + 2));
      expect(result.estimatedTokens, lessThan(fillLimit));

      // Nothing is sent twice: the summarised range is not in the tail.
      final covered = (await conversations.get(conversationId))!.summaryUpToSeq;
      final tailSeqs = await conversations.messages(conversationId);
      final tail = tailSeqs.where((m) => m.seq > covered);
      expect(tail, isNotEmpty);
      expect(result.messages.length - 2, tail.length);
    });

    test('the next message does not trigger another compaction', () async {
      await addMessages(overflowCount);
      final first = await build();
      final firstSegment = (await conversations.summaries(
        conversationId,
      )).single;

      await addMessages(1);
      final second = await build();
      final segments = await conversations.summaries(conversationId);

      expect(first.compacted, isTrue);
      expect(second.compacted, isFalse);
      expect(segments, hasLength(1));
      expect(segments.single.content, firstSegment.content);
      expect(second.messages, hasLength(first.messages.length + 1));
      for (var i = 0; i < first.messages.length; i++) {
        expect(second.messages[i].content, first.messages[i].content);
      }
    });

    test('a later compaction appends instead of rewriting', () async {
      await addMessages(overflowCount);
      await build();
      final firstSegment = (await conversations.summaries(
        conversationId,
      )).single;

      await addMessages(overflowCount);
      final second = await build();
      final segments = await conversations.summaries(conversationId);

      expect(second.compacted, isTrue);
      expect(segments, hasLength(2));
      expect(segments.first.content, firstSegment.content);
      expect(segments.last.seqEnd, greaterThan(segments.first.seqEnd));
    });

    test('many compactions merge instead of growing without bound', () async {
      for (var round = 0; round < 8; round++) {
        await addMessages(overflowCount);
        await build();
      }
      final segments = await conversations.summaries(conversationId);
      // Eight compactions, but never more than the cap: merging happened.
      expect(
        segments.length,
        lessThanOrEqualTo(ContextManager.maxSummarySegments),
      );
      expect(segments.first.seqStart, 1);
      expect(segments.every((segment) => segment.content.isNotEmpty), isTrue);
    });

    test('the per-message context rides on the last user message', () async {
      // The harness appends the user message before building, so the newest
      // message is the one the context belongs to.
      await addMessages(2);
      await addQuestion('这篇笔记讲了什么？');
      final result = await build(context: '<context>\n笔记：赠汪伦\n</context>');

      // The system message stays byte-identical: nothing per-message leaks in.
      expect(result.messages.first.content, '你是 Cici。');
      expect(result.messages.first.content, isNot(contains('赠汪伦')));

      // The newest user message carries it, right before what the user asked.
      final last = result.messages.last;
      expect(last.role.name, 'user');
      expect(last.content, startsWith('<context>'));
      expect(last.content, endsWith('这篇笔记讲了什么？'));
      expect(last.content, contains('笔记：赠汪伦'));
      expect(
        result.messages[result.messages.length - 2].content,
        isNot(contains('<context>')),
      );
    });

    test('changing the context does not disturb the prefix', () async {
      await addMessages(12);
      final tracker = PromptReuseTracker();
      final tools = <AiToolDefinition>[
        const AiToolDefinition(
          name: 'note_search',
          description: '检索笔记',
          inputSchema: {'type': 'object', 'properties': {}},
        ),
      ];
      Future<PromptReuse> measure(String context) async {
        final built = await build(context: context);
        return tracker.measure(
          conversationId: conversationId,
          tools: tools,
          systemPrompt: built.messages.first.content,
          stablePrompt: built.messages.first.content,
          messages: built.messages.sublist(1),
        );
      }

      await addQuestion('第一个问题');
      await measure('<context>\n笔记 A\n</context>');

      await addQuestion('第二个问题');
      final second = await measure('<context>\n笔记 B\n</context>');

      // System + every earlier message is reusable; only the new context and
      // the question at the tail are billed again.
      expect(second.ratio, greaterThan(0.85));
      final tailCost =
          TextTools.estimateTokens('第二个问题') +
          TextTools.estimateTokens('<context>\n笔记 B\n</context>');
      expect(
        second.promptTokens - second.reusedTokens,
        lessThan(tailCost + 60),
      );
    });

    test('a summary with no content never covers the transcript', () async {
      await addMessages(overflowCount);
      final degenerate = ContextManager(
        conversations: conversations,
        compactor: _EmptyShellCompactor(),
        settings: () => const AppSettings(contextCompaction: true),
      );
      final result = await degenerate.build(
        systemPrompt: '你是 Cici。',
        conversationId: conversationId,
        requirement: const RequirementSpec(
          goal: '测试压缩',
          rewrittenQuery: '测试压缩',
        ),
        budget: budget,
      );

      // Nothing was persisted, so the watermark stays put and the messages are
      // still reachable — they used to be marked covered by an empty summary.
      expect(result.compacted, isFalse);
      expect(await conversations.summaries(conversationId), isEmpty);
      expect((await conversations.get(conversationId))!.summaryUpToSeq, 0);
      expect(
        result.messages.any((m) => m.content.contains('已省略')),
        isTrue,
        reason: 'omitted turns must be declared, not silently dropped',
      );
      expect(
        result.estimatedTokens,
        lessThanOrEqualTo(budget.availableContext),
      );
    });

    test('manual compaction reports the tokens it removed', () async {
      await addMessages(overflowCount);
      final report = await manager.compactNow(conversationId: conversationId);

      expect(report.changed, isTrue);
      expect(report.messagesSummarized, overflowCount - 6);
      expect(report.messagesKept, 6);
      expect(report.tokensBefore, greaterThan(report.tokensAfter));
      expect(report.savedRatio, greaterThan(0.4));
      expect(await conversations.summaries(conversationId), hasLength(1));

      // "Before" is the transcript the prompt actually held. Counting the
      // summary this pass just wrote on both sides made the number look bigger
      // than any context ever was.
      final transcript = await conversations.messages(conversationId);
      final transcriptTokens = transcript.fold<int>(
        0,
        (sum, message) => sum + TextTools.estimateTokens(message.content) + 24,
      );
      expect(report.tokensBefore, transcriptTokens);

      // A second manual run has nothing left to summarise.
      final again = await manager.compactNow(conversationId: conversationId);
      expect(again.changed, isFalse);
      expect(await conversations.summaries(conversationId), hasLength(1));
    });

    test('a forced rebuild cuts a transcript that still fits', () async {
      // Above half the body (so there is something to cut) but below the fill
      // limit (so nothing would be compacted without the force flag).
      final cutCount = ((available * 0.5) / perMessage).ceil() + 3;
      await addMessages(cutCount);
      expect((await build()).compacted, isFalse);

      final result = await build(forceCompact: true);
      final segments = await conversations.summaries(conversationId);
      expect(result.compacted, isTrue);
      expect(segments, hasLength(1));
      // Half the body stays verbatim, so the next runs have room again.
      expect(result.messages.length, lessThan(cutCount + 2));
    });
  });

  group('summary validity', () {
    test('the shell a forced tool call can produce is rejected', () {
      // Observed in a real database: 36 messages covered by this.
      expect(
        isUsableSummary('<context_summary>\n会话摘要：\n</context_summary>'),
        isFalse,
      );
      expect(isUsableSummary(''), isFalse);
      expect(isUsableSummary('<context_summary>好的</context_summary>'), isFalse);
    });

    test('a summary that says something is accepted', () {
      expect(
        isUsableSummary(
          '<context_summary>\n会话摘要：用户要一份古诗词清单\n'
          '已做出的决定：\n- 只统计活跃笔记\n</context_summary>',
        ),
        isTrue,
      );
    });
  });
}

/// A compactor whose structured call came back empty, which is exactly what a
/// forced tool call does when the model ignores the schema.
class _EmptyShellCompactor extends ContextCompactor {
  _EmptyShellCompactor() : super(client: () => null);

  @override
  Future<String> compact({
    required List<AiMessage> messages,
    required RequirementSpec requirement,
    CancellationToken? cancellationToken,
    String? previousSummary,
    int perMessageChars = 600,
    int maxTranscriptTokens = 24000,
  }) async => '<context_summary>\n会话摘要：\n</context_summary>';
}
