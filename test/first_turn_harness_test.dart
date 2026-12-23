// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/agent/context/compactor.dart';
import 'package:open_note/agent/context/context_manager.dart';
import 'package:open_note/agent/context/requirement_rewriter.dart';
import 'package:open_note/agent/harness/agent_harness.dart';
import 'package:open_note/agent/harness/agent_types.dart';
import 'package:open_note/agent/memory/memory_service.dart';
import 'package:open_note/agent/rag/retriever.dart';
import 'package:open_note/agent/skills/skill_loader.dart';
import 'package:open_note/agent/skills/skill_registry.dart';
import 'package:open_note/agent/tools/tool_deps.dart';
import 'package:open_note/agent/tools/tool_registry.dart';
import 'package:open_note/ai/ai_client.dart';
import 'package:open_note/ai/models.dart';
import 'package:open_note/core/cancellation.dart';
import 'package:open_note/core/event_bus.dart';
import 'package:open_note/core/security/secret_vault.dart';
import 'package:open_note/data/database/app_database.dart';
import 'package:open_note/data/database/chunk_dao.dart';
import 'package:open_note/data/database/conversation_dao.dart';
import 'package:open_note/data/database/event_dao.dart';
import 'package:open_note/data/database/extension_dao.dart';
import 'package:open_note/data/database/memory_dao.dart';
import 'package:open_note/data/database/note_dao.dart';
import 'package:open_note/data/database/settings_dao.dart';
import 'package:open_note/domain/ai_provider.dart';
import 'package:open_note/domain/conversation.dart';
import 'package:open_note/domain/tool_call.dart';
import 'package:open_note/services/embedding_client.dart';
import 'package:open_note/services/python_gateway.dart';
import 'package:open_note/services/settings_store.dart';

class _RouteClient extends AiClient {
  _RouteClient(super.config, {required this.route});

  final Map<String, Object?> route;
  final List<AiRequest> completeRequests = [];
  final List<AiRequest> streamRequests = [];

  @override
  Future<AiResponse> complete(
    AiRequest request, {
    CancellationToken? cancellationToken,
  }) async {
    completeRequests.add(request);
    final tool = request.toolChoice.name;
    if (tool == 'submit_first_turn_decision') {
      return _toolResponse(tool!, route);
    }
    if (tool == 'submit_requirement') {
      return _toolResponse(tool!, {
        'goal': '整理清单',
        'rewrittenQuery': '整理一份清单',
        'language': 'zh',
        'needsClarification': false,
        'risk': 'low',
      });
    }
    throw StateError('Unexpected structured request: $tool');
  }

  @override
  Stream<AiStreamEvent> stream(
    AiRequest request, {
    CancellationToken? cancellationToken,
  }) {
    streamRequests.add(request);
    return Stream<AiStreamEvent>.fromIterable(const [
      AiTextDelta('整理好了。'),
      AiDone(finishReason: AiFinishReason.stop),
    ]);
  }
}

AiResponse _toolResponse(String name, Map<String, Object?> arguments) =>
    AiResponse(
      text: '',
      toolCalls: [
        ToolCall(
          id: 'call-1',
          name: name,
          argumentsJson: jsonEncode(arguments),
        ),
      ],
      finishReason: AiFinishReason.toolCalls,
    );

class _CountingRetriever extends RagRetriever {
  _CountingRetriever({
    required super.chunks,
    required super.notes,
    required super.embeddings,
  });

  int calls = 0;

  @override
  Future<List<RetrievedChunk>> retrieve(
    String query, {
    int topK = 8,
    String? noteId,
    Set<String>? excludeNoteIds,
  }) async {
    calls++;
    return const [];
  }
}

class _UnusedToolDependencies implements ToolDependencies {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError(
    'Tool dependencies are not used in the first-turn chat test',
  );
}

class _HarnessFixture {
  _HarnessFixture._({
    required this.directory,
    required this.database,
    required this.conversations,
    required this.client,
    required this.retriever,
    required this.harness,
  });

  final Directory directory;
  final AppDatabase database;
  final ConversationDao conversations;
  final _RouteClient client;
  final _CountingRetriever retriever;
  final AgentHarness harness;

  static Future<_HarnessFixture> create({
    required Map<String, Object?> route,
  }) async {
    final directory = await Directory.systemTemp.createTemp('opennote_route_');
    final database = await AppDatabase.open(overridePath: directory.path);
    final settingsDao = SettingsDao(database);
    final vault = SecretVault(directory);
    await vault.init();
    final settings = SettingsStore(dao: settingsDao, vault: vault);
    await settings.load();
    await settings.update(settings.settings.copyWith(autoTitle: false));

    final events = EventBus();
    final notes = NoteDao(database);
    final conversations = ConversationDao(database);
    final chunks = ChunkDao(database);
    final embeddings = EmbeddingClient(
      gateway: PythonGateway(),
      settings: () => settings.settings,
      provider: () => settings.settings.activeProvider,
    );
    final retriever = _CountingRetriever(
      chunks: chunks,
      notes: notes,
      embeddings: embeddings,
    );
    final memory = MemoryService(dao: MemoryDao(database), events: events);
    final client = _RouteClient(
      const AiProviderConfig(
        id: 'test',
        name: 'Test',
        protocol: AiProtocol.openaiCompatible,
        baseUrl: 'https://api.example.com/v1',
        apiKey: 'test-key',
        defaultModel: 'main-model',
        fastModel: 'fast-model',
        contextWindow: 128000,
        maxOutputTokens: 4096,
      ),
      route: route,
    );
    final harness = AgentHarness(
      settings: settings,
      conversations: conversations,
      notes: notes,
      contextManager: ContextManager(
        conversations: conversations,
        compactor: ContextCompactor(client: () => null),
        settings: () => settings.settings,
      ),
      requirementRewriter: RequirementRewriter(client: () => client),
      tools: ToolRegistry(),
      toolDependencies: _UnusedToolDependencies(),
      skills: SkillRegistry(dao: ExtensionDao(database), loader: SkillLoader()),
      memory: memory,
      retriever: retriever,
      usage: UsageDao(database),
      events: events,
      aiClient: () => client,
    );
    return _HarnessFixture._(
      directory: directory,
      database: database,
      conversations: conversations,
      client: client,
      retriever: retriever,
      harness: harness,
    );
  }

  Future<void> dispose() async {
    await database.close();
    await directory.delete(recursive: true);
  }
}

void main() {
  test(
    'a new Agent conversation greeting skips retrieval and the main model',
    () async {
      final fixture = await _HarnessFixture.create(
        route: {'intent': 'chat', 'reply': '哥哥，你好呀～茜茜在呢！'},
      );
      addTearDown(fixture.dispose);
      final conversation = await fixture.conversations.create(mode: 'agent');

      final events = await fixture.harness
          .run(
            AgentRunRequest(
              conversationId: conversation.id,
              userMessage: '你好呀',
            ),
          )
          .toList();

      expect(fixture.client.streamRequests, isEmpty);
      expect(fixture.retriever.calls, 0);
      expect(
        fixture.client.completeRequests.where(
          (request) => request.toolChoice.name == 'submit_first_turn_decision',
        ),
        hasLength(1),
      );
      expect(events.whereType<EvidenceRetrieved>(), isEmpty);
      expect(events.whereType<TextDelta>().single.text, '哥哥，你好呀～茜茜在呢！');
      final finished = events.whereType<RunFinished>().single;
      expect(finished.result.text, '哥哥，你好呀～茜茜在呢！');
      expect(finished.result.turns, 1);
      final messages = await fixture.conversations.messages(conversation.id);
      expect(messages.map((message) => message.role), [
        MessageRole.user,
        MessageRole.assistant,
      ]);
      expect(messages.last.meta['firstTurnRoute'], 'chat');
      expect(messages.last.citations, isEmpty);
    },
  );

  test(
    'a task first turn reuses the router requirement without another rewrite',
    () async {
      final fixture = await _HarnessFixture.create(
        route: {
          'intent': 'task',
          'requirement': {
            'goal': '整理清单',
            'rewrittenQuery': '整理一份清单',
            'language': 'zh',
            'needsClarification': false,
            'risk': 'low',
          },
        },
      );
      addTearDown(fixture.dispose);
      final conversation = await fixture.conversations.create(mode: 'agent');

      final events = await fixture.harness
          .run(
            AgentRunRequest(
              conversationId: conversation.id,
              userMessage: '你好像很忙，帮我整理一份清单',
            ),
          )
          .toList();

      expect(fixture.retriever.calls, 1);
      expect(fixture.client.streamRequests, hasLength(1));
      expect(fixture.client.completeRequests, hasLength(1));
      expect(
        events.whereType<RequirementReady>().single.requirement.goal,
        '整理清单',
      );
      expect(events.whereType<RunFinished>().single.result.text, '整理好了。');
    },
  );

  test('only the first turn uses the route in an Agent conversation', () async {
    final fixture = await _HarnessFixture.create(
      route: {'intent': 'chat', 'reply': '你好呀～'},
    );
    addTearDown(fixture.dispose);
    final conversation = await fixture.conversations.create(mode: 'agent');

    await fixture.harness
        .run(
          AgentRunRequest(conversationId: conversation.id, userMessage: '你好呀'),
        )
        .toList();
    await fixture.harness
        .run(
          AgentRunRequest(
            conversationId: conversation.id,
            userMessage: '帮我整理一份清单',
          ),
        )
        .toList();

    final routes = fixture.client.completeRequests.where(
      (request) => request.toolChoice.name == 'submit_first_turn_decision',
    );
    expect(routes, hasLength(1));
    expect(
      fixture.client.completeRequests.where(
        (request) => request.toolChoice.name == 'submit_requirement',
      ),
      hasLength(1),
    );
    expect(fixture.client.streamRequests, hasLength(1));
  });
}
