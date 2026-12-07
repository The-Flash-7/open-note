// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/agent/context/compactor.dart';
import 'package:open_note/agent/context/context_manager.dart';
import 'package:open_note/data/database/app_database.dart';
import 'package:open_note/data/database/conversation_dao.dart';
import 'package:open_note/domain/app_settings.dart';
import 'package:open_note/domain/conversation.dart';
import 'package:open_note/domain/skill.dart';
import 'package:open_note/domain/tool_call.dart';
import 'package:open_note/services/conversation_exporter.dart';

void main() {
  group('skill tags', () {
    test('read from a YAML list and from a comma separated string', () {
      final fromList = SkillManifest.fromFrontmatter({
        'name': 'weekly-review',
        'description': '每周复盘',
        'tags': ['周报', '写作'],
      });
      expect(fromList.tags, ['周报', '写作']);

      final fromString = SkillManifest.fromFrontmatter({
        'name': 'weekly-review',
        'description': '每周复盘',
        'tags': '周报, 写作，团队',
      });
      expect(fromString.tags, ['周报', '写作', '团队']);

      final none = SkillManifest.fromFrontmatter({
        'name': 'plain',
        'description': '没有标签',
      });
      expect(none.tags, isEmpty);
      expect(none.toJson().containsKey('tags'), isFalse);
    });

    test('duplicates and over-long tags are dropped', () {
      final manifest = SkillManifest.fromFrontmatter({
        'name': 'dedupe',
        'description': 'x',
        'tags': ['a', 'a', ' ', 'x' * 33, 'b'],
      });
      expect(manifest.tags, ['a', 'b']);
    });
  });

  group('conversation export', () {
    final conversation = Conversation(
      id: 'c1',
      title: '天气与出行/建议',
      mode: 'agent',
      createdAt: DateTime(2026, 12, 1, 14, 30),
      updatedAt: DateTime(2026, 12, 1, 14, 38),
    );
    final messages = [
      ChatMessage(
        id: 'm1',
        conversationId: 'c1',
        role: MessageRole.user,
        content: '帮我看下这三个城市的天气',
        createdAt: DateTime(2026, 12, 1, 14, 31),
      ),
      ChatMessage(
        id: 'm2',
        conversationId: 'c1',
        role: MessageRole.assistant,
        content: '三个城市都没有降水。',
        thinking: '先查天气接口',
        createdAt: DateTime(2026, 12, 1, 14, 38),
        citations: const [Citation(noteId: 'n1', title: '出行清单', snippet: '带伞')],
        toolCalls: const [
          ToolCall(
            id: 't1',
            name: 'web_fetch',
            argumentsJson: '{"url":"https://example.com"}',
          ),
        ],
      ),
    ];

    test('file name drops characters the file system rejects', () {
      final name = const ConversationExporter().suggestFileName(conversation);
      expect(name.contains('/'), isFalse);
      expect(name.endsWith('.zip'), isTrue);
    });

    test('zip holds readable markdown and the full transcript', () {
      final bytes = const ConversationExporter().build(
        conversation: conversation,
        messages: messages,
        now: DateTime(2026, 12, 1, 15),
      );
      final archive = ZipDecoder().decodeBytes(bytes);
      final names = archive.files.map((file) => file.name).toSet();
      expect(names, containsAll(['conversation.md', 'conversation.json']));

      final markdown = utf8.decode(
        archive.findFile('conversation.md')!.content as List<int>,
      );
      expect(markdown, contains('# 天气与出行/建议'));
      expect(markdown, contains('帮我看下这三个城市的天气'));
      expect(markdown, contains('三个城市都没有降水。'));
      expect(markdown, contains('思考过程'));
      expect(markdown, contains('web_fetch'));
      expect(markdown, contains('《出行清单》'));

      final json =
          jsonDecode(
                utf8.decode(
                  archive.findFile('conversation.json')!.content as List<int>,
                ),
              )
              as Map<String, Object?>;
      expect(json['formatVersion'], ConversationExporter.formatVersion);
      final conversationJson = json['conversation'] as Map<String, Object?>;
      expect(conversationJson['title'], '天气与出行/建议');
      final messagesJson = json['messages'] as List<Object?>;
      expect(messagesJson, hasLength(2));
      final assistant = messagesJson[1] as Map<String, Object?>;
      expect(assistant['thinking'], '先查天气接口');
    });
  });

  group('manual compaction', () {
    late Directory directory;
    late AppDatabase database;
    late ConversationDao conversations;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('opennote_compact_');
      database = await AppDatabase.open(overridePath: directory.path);
      conversations = ConversationDao(database);
    });

    tearDown(() async {
      await database.close();
      await directory.delete(recursive: true);
    });

    ContextManager manager() => ContextManager(
      conversations: conversations,
      // No client: the compactor falls back to its deterministic summary.
      compactor: ContextCompactor(client: () => null),
      settings: () => const AppSettings(),
    );

    test('keeps the newest messages and records the covered seq', () async {
      final conversation = await conversations.create(title: '压缩测试');
      for (var i = 0; i < 12; i++) {
        await conversations.append(
          ChatMessage(
            id: 'm$i',
            conversationId: conversation.id,
            role: i.isEven ? MessageRole.user : MessageRole.assistant,
            content: i.isEven ? '用户需求 $i' : '助手答复 $i',
          ),
        );
      }

      final report = await manager().compactNow(
        conversationId: conversation.id,
        keepRecent: 4,
      );
      expect(report.changed, isTrue);
      expect(report.messagesBefore, 12);
      expect(report.messagesSummarized, 8);
      expect(report.messagesKept, 4);

      final saved = await conversations.get(conversation.id);
      expect(saved!.summary, contains('<context_summary>'));
      expect(saved.summary, contains('用户需求 0'));
      expect(saved.summary, isNot(contains('用户需求 10')));
      expect(saved.summaryUpToSeq, report.coveredUpToSeq);

      // Nothing new to cover on a second pass.
      final again = await manager().compactNow(
        conversationId: conversation.id,
        keepRecent: 4,
      );
      expect(again.changed, isFalse);
    });

    test('a short conversation is left alone', () async {
      final conversation = await conversations.create(title: '很短');
      await conversations.append(
        ChatMessage(
          id: 'only',
          conversationId: conversation.id,
          role: MessageRole.user,
          content: '只有一句',
        ),
      );
      final report = await manager().compactNow(
        conversationId: conversation.id,
      );
      expect(report.changed, isFalse);
      expect((await conversations.get(conversation.id))!.summary, isNull);
    });
  });
}
