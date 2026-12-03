// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/agent/memory/memory_service.dart';
import 'package:open_note/core/event_bus.dart';
import 'package:open_note/data/database/app_database.dart';
import 'package:open_note/data/database/conversation_dao.dart';
import 'package:open_note/data/database/event_dao.dart';
import 'package:open_note/data/database/memory_dao.dart';
import 'package:open_note/data/database/note_dao.dart';
import 'package:open_note/domain/category.dart';
import 'package:open_note/domain/conversation.dart';
import 'package:open_note/domain/memory.dart';
import 'package:open_note/domain/note.dart';

void main() {
  _usageAttributionTest();
  _summarySegmentsTest();
  _memoryPreferenceRecallTest();
  test('database creates schema and supports note search', () async {
    final directory = await Directory.systemTemp.createTemp('opennote_db_');
    final database = await AppDatabase.open(overridePath: directory.path);
    try {
      final dao = NoteDao(database);
      await dao.upsert(
        Note(
          id: 'n1',
          title: '会议纪要',
          content: '# 周会\n\n决定下周上线检索功能。',
          tags: const ['work'],
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );
      final list = await dao.list();
      expect(list, hasLength(1));
      expect(list.first.title, '会议纪要');
      final search = await dao.list(query: '检索');
      expect(search, hasLength(1));
      await dao.softDelete('n1');
      expect(await dao.list(), isEmpty);
      await dao.restore('n1');
      expect(await dao.list(), hasLength(1));
    } finally {
      await database.close();
      await directory.delete(recursive: true);
    }
  });

  test('category counts and batch mutations stay consistent', () async {
    final directory = await Directory.systemTemp.createTemp('opennote_batch_');
    final database = await AppDatabase.open(overridePath: directory.path);
    try {
      final dao = NoteDao(database);
      final root = await dao.createCategory('阅读');
      final child = await dao.createCategory('科幻', parentId: root);
      for (final id in ['b1', 'b2', 'b3']) {
        await dao.upsert(
          Note(
            id: id,
            title: id,
            content: '内容 $id',
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          ),
        );
      }

      await dao.setCategoryMany(['b1', 'b2'], child);
      final categories = await dao.categories();
      expect(
        categories.firstWhere((category) => category.id == child).noteCount,
        2,
      );
      expect(await dao.list(categoryIds: [root, child]), hasLength(2));

      await dao.setFavoriteMany(['b1', 'b2'], true);
      await dao.setPinnedMany(['b1'], true);
      expect((await dao.get('b1'))?.isFavorite, isTrue);
      expect((await dao.get('b2'))?.isPinned, isFalse);
      expect((await dao.get('b1'))?.isPinned, isTrue);

      await dao.softDeleteMany(['b1', 'b2']);
      expect(await dao.list(), hasLength(1));
      expect(await dao.list(deletedOnly: true), hasLength(2));
      await dao.restoreMany(['b1', 'b2']);
      expect(await dao.list(), hasLength(3));

      await dao.hardDeleteMany(['b1', 'b2']);
      expect(await dao.get('b1', includeDeleted: true), isNull);
      expect(await dao.get('b2', includeDeleted: true), isNull);
      expect(
        (await dao.categories()).firstWhere((c) => c.id == child).noteCount,
        0,
      );
    } finally {
      await database.close();
      await directory.delete(recursive: true);
    }
  });

  test('deleting a category cascades through children', () async {
    final directory = await Directory.systemTemp.createTemp('opennote_cat_');
    final database = await AppDatabase.open(overridePath: directory.path);
    try {
      final dao = NoteDao(database);
      final root = await dao.createCategory('工作');
      final child = await dao.createCategory('项目', parentId: root);
      await dao.upsert(
        Note(
          id: 'n2',
          title: '项目周报',
          content: '本周进展',
          categoryId: child,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );
      expect(await dao.countNotesInCategories([root, child]), 1);
      expect(await dao.list(categoryIds: [root, child]), hasLength(1));

      final affected = await dao.deleteCategoryTree(
        root,
        strategy: CategoryDeleteStrategy.releaseNotes,
      );
      expect(affected, ['n2']);
      expect(await dao.categories(), isEmpty);
      expect((await dao.get('n2'))?.categoryId, isNull);

      final root2 = await dao.createCategory('资料');
      await dao.upsert((await dao.get('n2'))!.copyWith(categoryId: root2));
      await dao.deleteCategoryTree(
        root2,
        strategy: CategoryDeleteStrategy.trashNotes,
      );
      expect(await dao.list(), isEmpty);
      expect((await dao.get('n2', includeDeleted: true))?.isDeleted, isTrue);
    } finally {
      await database.close();
      await directory.delete(recursive: true);
    }
  });
}

/// A run is recorded once, right after its conversation's last assistant
/// message, so usage rows are attributed by that message. The meter used to
/// reset to zero when a conversation was reopened.
void _usageAttributionTest() {
  test('token usage follows the conversation that produced it', () async {
    final directory = await Directory.systemTemp.createTemp('opennote_usage_');
    final database = await AppDatabase.open(overridePath: directory.path);
    try {
      final conversations = ConversationDao(database);
      final usage = UsageDao(database);
      final alpha = await conversations.create(title: 'A');
      final beta = await conversations.create(title: 'B');

      Future<void> appendAnswer(String conversationId, String text) async {
        await conversations.append(
          ChatMessage(
            id: '${conversationId}_${text}',
            conversationId: conversationId,
            role: MessageRole.assistant,
            content: text,
            createdAt: DateTime.now(),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }

      Future<void> recordRun(
        int total, {
        int? reused,
        bool measured = true,
        bool legacyKey = false,
      }) async {
        await usage.record(
          runId: 'run_$total',
          provider: 'deepseek',
          model: 'deepseek-flash',
          promptTokens: total,
          completionTokens: 0,
          totalTokens: total,
          meta: reused == null
              ? const {}
              : {
                  'cache': {
                    'prompt': total,
                    // PromptReuse writes `reuse`; `reused` is the early test
                    // shape that must keep being readable.
                    (legacyKey ? 'reused' : 'reuse'): reused,
                    if (!legacyKey) 'measured': measured,
                  },
                },
        );
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }

      await appendAnswer(alpha.id, 'a1');
      await recordRun(120, reused: 60);
      await appendAnswer(alpha.id, 'a2');
      await recordRun(80, reused: 60);
      await appendAnswer(beta.id, 'b1');
      await recordRun(500);

      final alphaUsage = await usage.forConversation(alpha.id);
      expect(alphaUsage.tokens, 200);
      expect(alphaUsage.runs, 2);
      // Only the run that was measured counts towards the hit rate.
      expect(alphaUsage.cacheRuns, 2);
      expect(alphaUsage.cachePrompt, 200);
      expect(alphaUsage.cacheReused, 120);
      expect(alphaUsage.cacheRate, closeTo(0.6, 1e-9));
      expect(alphaUsage.lastPrompt, 80);
      expect(alphaUsage.lastReused, 60);
      expect(alphaUsage.lastRate, closeTo(0.75, 1e-9));

      final betaUsage = await usage.forConversation(beta.id);
      expect(betaUsage.tokens, 500);
      // No cache block recorded: the rate is unknown rather than zero.
      expect(betaUsage.cacheRate, isNull);
      expect(betaUsage.lastPrompt, 0);

      final empty = await conversations.create(title: 'C');
      final emptyUsage = await usage.forConversation(empty.id);
      expect(emptyUsage.tokens, 0);
      expect(emptyUsage.runs, 0);
      expect(emptyUsage.cacheRate, isNull);

      // First run of a conversation: there is no earlier prompt to compare
      // with, so the rate stays unknown instead of turning into 0%.
      final fresh = await conversations.create(title: 'D');
      await appendAnswer(fresh.id, 'd1');
      await recordRun(90, reused: 0, measured: false);
      final freshUsage = await usage.forConversation(fresh.id);
      expect(freshUsage.tokens, 90);
      expect(freshUsage.runs, 1);
      expect(freshUsage.cacheRuns, 0);
      expect(freshUsage.cacheRate, isNull);
      expect(freshUsage.lastRate, isNull);

      // Rows written before `measured` existed still count when they reused
      // a prefix, so old conversations keep their history.
      final legacy = await conversations.create(title: 'E');
      await appendAnswer(legacy.id, 'e1');
      await recordRun(100, reused: 40, legacyKey: true);
      final legacyUsage = await usage.forConversation(legacy.id);
      expect(legacyUsage.cacheRate, closeTo(0.4, 1e-9));
      expect(legacyUsage.lastRate, closeTo(0.4, 1e-9));
    } finally {
      await database.close();
      await directory.delete(recursive: true);
    }
  });
}

void _summarySegmentsTest() {
  test(
    'summary segments append, merge and disappear with the conversation',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'opennote_summary_',
      );
      final database = await AppDatabase.open(overridePath: directory.path);
      try {
        final conversations = ConversationDao(database);
        final conversation = await conversations.create(title: '长对话');
        final id = conversation.id;

        expect(await conversations.summaries(id), isEmpty);

        await conversations.appendSummary(
          conversationId: id,
          seqStart: 1,
          seqEnd: 10,
          content: '第一段：目标与约束。',
        );
        await conversations.appendSummary(
          conversationId: id,
          seqStart: 11,
          seqEnd: 20,
          content: '第二段：后续决定。',
        );

        final segments = await conversations.summaries(id);
        expect(segments, hasLength(2));
        expect(segments.first.content, contains('第一段'));
        expect(segments.last.seqEnd, 20);

        // The legacy single-string columns stay usable for exports and the
        // context estimate: they mirror the concatenation and the watermark.
        final stored = await conversations.get(id);
        expect(stored!.summary, contains('第一段'));
        expect(stored.summary, contains('第二段'));
        expect(stored.summaryUpToSeq, 20);

        await conversations.mergeSummaries(
          conversationId: id,
          content: '合并后的摘要。',
        );
        final merged = await conversations.summaries(id);
        expect(merged, hasLength(1));
        expect(merged.single.content, '合并后的摘要。');
        expect(merged.single.seqStart, 1);
        expect(merged.single.seqEnd, 20);
        expect((await conversations.get(id))!.summary, '合并后的摘要。');

        await conversations.delete(id);
        expect(await conversations.summaries(id), isEmpty);
      } finally {
        await database.close();
        await directory.delete(recursive: true);
      }
    },
  );
}

void _memoryPreferenceRecallTest() {
  test(
    'standing preferences are recalled even when the query is busy',
    () async {
      final directory = await Directory.systemTemp.createTemp('opennote_mem_');
      final database = await AppDatabase.open(overridePath: directory.path);
      try {
        final dao = MemoryDao(database);
        final service = MemoryService(dao: dao, events: EventBus());
        final now = DateTime.now();
        for (var i = 0; i < 8; i++) {
          await dao.upsert(
            Memory(
              id: 'fact$i',
              layer: MemoryLayer.semantic,
              kind: MemoryKind.fact,
              title: '定投事实 $i',
              content: '关于定投与指数的第 $i 条事实，用于占满召回名额。',
              confidence: 0.9,
              importance: 0.9,
              createdAt: now,
              updatedAt: now,
            ),
          );
        }
        await dao.upsert(
          Memory(
            id: 'pref',
            layer: MemoryLayer.semantic,
            kind: MemoryKind.preference,
            title: '称呼偏好',
            content: '用户要求以后称呼他为「哥哥」。',
            confidence: 0.95,
            importance: 0.8,
            createdAt: now,
            updatedAt: now,
          ),
        );

        final pinned = await service.recall(
          '定投 指数 事实',
          limit: 4,
          includePinned: true,
        );
        expect(pinned.map((m) => m.id), contains('pref'));
        expect(pinned.length, lessThanOrEqualTo(4));

        // The same query without pinning (used by the memory search tool) must
        // stay a plain relevance search.
        final searched = await service.recall('定投 指数 事实', limit: 4);
        expect(searched.map((m) => m.id), isNot(contains('pref')));
      } finally {
        await database.close();
        await directory.delete(recursive: true);
      }
    },
  );
}
