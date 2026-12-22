// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/agent/context/budget.dart';
import 'package:open_note/agent/context/compactor.dart';
import 'package:open_note/agent/context/context_manager.dart';
import 'package:open_note/agent/harness/agent_types.dart';
import 'package:open_note/ai/ai_client.dart';
import 'package:open_note/ai/anthropic_model_capabilities.dart';
import 'package:open_note/ai/anthropic_provider.dart';
import 'package:open_note/ai/models.dart';
import 'package:open_note/core/json.dart';
import 'package:open_note/data/database/app_database.dart';
import 'package:open_note/data/database/conversation_dao.dart';
import 'package:open_note/domain/ai_provider.dart';
import 'package:open_note/domain/app_settings.dart';
import 'package:open_note/domain/conversation.dart';
import 'package:open_note/domain/tool_call.dart';

const _sonnet56 = 'claude-sonnet-5-6';
const _toolName = 'submit_context_summary';

const _tool = AiToolDefinition(
  name: _toolName,
  description: 'submit a structured summary',
  inputSchema: {
    'type': 'object',
    'properties': {
      'summary': {'type': 'string'},
    },
    'required': ['summary'],
  },
);

AiProviderConfig _config(
  String baseUrl, {
  String model = _sonnet56,
  Map<String, String> headers = const {},
}) => AiProviderConfig(
  id: 'test-anthropic',
  name: 'Test Anthropic',
  protocol: AiProtocol.anthropic,
  baseUrl: baseUrl,
  apiKey: 'test-key',
  defaultModel: model,
  fastModel: model,
  models: const [AiModelInfo(id: _sonnet56, contextWindow: 1000000)],
  headers: headers,
);

AiMessage _user() => const AiMessage(role: AiRole.user, content: 'Summarize');

String _encode(Map<String, Object?> payload) =>
    'event: ${payload['type']}\ndata: ${jsonEncode(payload)}\n\n';

String _streamText(String text, {String model = _sonnet56}) {
  final events = <Map<String, Object?>>[
    {
      'type': 'message_start',
      'message': {
        'id': 'msg_1',
        'type': 'message',
        'role': 'assistant',
        'model': model,
        'content': <Object?>[],
        'stop_reason': null,
        'stop_sequence': null,
        'usage': {'input_tokens': 10, 'output_tokens': 1},
      },
    },
    {
      'type': 'content_block_start',
      'index': 0,
      'content_block': {'type': 'text', 'text': ''},
    },
    {
      'type': 'content_block_delta',
      'index': 0,
      'delta': {'type': 'text_delta', 'text': text},
    },
    {
      'type': 'message_delta',
      'delta': {'stop_reason': 'end_turn', 'stop_sequence': null},
      'usage': {'output_tokens': 5},
    },
    {'type': 'message_stop'},
  ];
  return events.map(_encode).join();
}

String _thinkingToolStream({String model = _sonnet56}) {
  final events = <Map<String, Object?>>[
    {
      'type': 'message_start',
      'message': {
        'id': 'msg_1',
        'type': 'message',
        'role': 'assistant',
        'model': model,
        'content': <Object?>[],
        'stop_reason': null,
        'stop_sequence': null,
        'usage': {'input_tokens': 10, 'output_tokens': 1},
      },
    },
    {
      'type': 'content_block_start',
      'index': 0,
      'content_block': {'type': 'thinking', 'thinking': '', 'signature': ''},
    },
    {
      'type': 'content_block_delta',
      'index': 0,
      'delta': {'type': 'thinking_delta', 'thinking': 'I will summarize it.'},
    },
    {
      'type': 'content_block_delta',
      'index': 0,
      'delta': {'type': 'signature_delta', 'signature': 'signed-thinking'},
    },
    {
      'type': 'content_block_start',
      'index': 1,
      'content_block': {'type': 'text', 'text': ''},
    },
    {
      'type': 'content_block_delta',
      'index': 1,
      'delta': {'type': 'text_delta', 'text': 'Working on it.'},
    },
    {
      'type': 'content_block_start',
      'index': 2,
      'content_block': {
        'type': 'tool_use',
        'id': 'toolu_1',
        'name': _toolName,
        'input': <String, Object?>{},
      },
    },
    {
      'type': 'content_block_delta',
      'index': 2,
      'delta': {'type': 'input_json_delta', 'partial_json': '{"summary":'},
    },
    {
      'type': 'content_block_delta',
      'index': 2,
      'delta': {
        'type': 'input_json_delta',
        'partial_json': '"A short summary"}',
      },
    },
    {
      'type': 'message_delta',
      'delta': {'stop_reason': 'tool_use', 'stop_sequence': null},
      'usage': {'output_tokens': 30},
    },
    {'type': 'message_stop'},
  ];
  return events.map(_encode).join();
}

String _schemaFailureStream() {
  final events = <Map<String, Object?>>[
    {
      'type': 'message_start',
      'message': {
        'id': 'msg_1',
        'type': 'message',
        'role': 'assistant',
        'model': _sonnet56,
        'content': <Object?>[],
        'stop_reason': null,
        'stop_sequence': null,
        'usage': {'input_tokens': 10, 'output_tokens': 1},
      },
    },
    {
      'type': 'message_delta',
      'delta': {
        'stop_reason': 'schema_enforcement_failed',
        'stop_sequence': null,
      },
      'usage': {'output_tokens': 5},
    },
    {'type': 'message_stop'},
  ];
  return events.map(_encode).join();
}

class _FakeAnthropicServer {
  _FakeAnthropicServer._(this._server, this._responses);

  final HttpServer _server;
  final Queue<String> _responses;
  final List<Map<String, dynamic>> bodies = [];
  final List<Map<String, String>> headers = [];

  String get baseUrl => 'http://127.0.0.1:${_server.port}';

  static Future<_FakeAnthropicServer> start(List<String> responses) async {
    final server = _FakeAnthropicServer._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      Queue.of(responses),
    );
    server._server.listen(server._handle);
    return server;
  }

  Future<void> _handle(HttpRequest request) async {
    final raw = await utf8.decoder.bind(request).join();
    bodies.add(Json.asMap(jsonDecode(raw)));
    final captured = <String, String>{};
    request.headers.forEach((name, values) {
      captured[name.toLowerCase()] = values.join(',');
    });
    headers.add(captured);

    final response = _responses.isEmpty
        ? _streamText('fallback')
        : _responses.removeFirst();
    request.response.headers.contentType = ContentType(
      'text',
      'event-stream',
      charset: 'utf-8',
    );
    request.response.write(response);
    await request.response.close();
  }

  Future<void> close() => _server.close(force: true);
}

void main() {
  group('Claude model capabilities', () {
    test('the current presets expose the four requested models', () {
      final preset = AiProviderPresets.anthropic();
      expect(preset.defaultModel, _sonnet56);
      expect(preset.fastModel, 'claude-haiku-5-5');
      expect(preset.models.map((model) => model.id), [
        'claude-sonnet-5-6',
        'claude-opus-5-6',
        'claude-haiku-5-5',
        'claude-fable-5-2',
      ]);
      expect(
        preset.models.every((model) => model.maxOutputTokens == 128000),
        isTrue,
      );
    });

    test('distinguishes sampling, forced tools, and structured v2', () {
      const legacy = 'claude-sonnet-4-6';
      const adaptive = 'claude-opus-4-8';
      const noForced = 'claude-sonnet-5-5';
      const haiku55 = 'claude-haiku-5-5';

      expect(
        AnthropicModelCapabilities.forModel(legacy).acceptsSamplingParameters,
        isTrue,
      );
      expect(
        AnthropicModelCapabilities.forModel(legacy).supportsForcedToolChoice,
        isTrue,
      );
      expect(
        AnthropicModelCapabilities.forModel(adaptive).acceptsSamplingParameters,
        isFalse,
      );
      expect(
        AnthropicModelCapabilities.forModel(adaptive).supportsForcedToolChoice,
        isTrue,
      );
      expect(
        AnthropicModelCapabilities.forModel(noForced).supportsForcedToolChoice,
        isFalse,
      );
      expect(
        AnthropicModelCapabilities.forModel(haiku55).supportsForcedToolChoice,
        isTrue,
      );
      expect(
        AnthropicModelCapabilities.forModel(noForced).usesStructuredOutputsV2,
        isFalse,
      );
      expect(
        AnthropicModelCapabilities.forModel(_sonnet56).usesStructuredOutputsV2,
        isTrue,
      );
    });

    test('covers every requested model with the right request shape', () {
      const expected = <String, (bool, bool, bool, bool)>{
        'claude-opus-5-6': (false, false, true, true),
        'claude-sonnet-5-6': (false, false, true, true),
        'claude-fable-5-2': (false, false, false, true),
        'claude-mythos-5-2': (false, false, false, true),
        'claude-opus-5-5': (false, false, false, true),
        'claude-sonnet-5-5': (false, false, false, true),
        'claude-haiku-5-5': (false, true, false, true),
        'claude-fable-5-1': (false, false, false, true),
        'claude-opus-5': (false, true, false, false),
        'claude-sonnet-5': (false, true, false, false),
        'claude-opus-4-8': (false, true, false, false),
        'claude-opus-4-7': (false, true, false, false),
        'claude-opus-4-6': (true, true, false, false),
        'claude-sonnet-4-6': (true, true, false, false),
        'claude-haiku-4-5-20251001': (true, true, false, false),
      };
      for (final entry in expected.entries) {
        final capabilities = AnthropicModelCapabilities.forModel(entry.key);
        expect(
          (
            capabilities.acceptsSamplingParameters,
            capabilities.supportsForcedToolChoice,
            capabilities.usesStructuredOutputsV2,
            capabilities.supportsThinkingBlockRecovery,
          ),
          entry.value,
          reason: entry.key,
        );
      }
    });

    test('dated snapshots keep their family rules', () {
      final legacy = AnthropicModelCapabilities.forModel(
        'claude-haiku-4-5-20251001',
      );
      expect(legacy.acceptsSamplingParameters, isTrue);
      expect(legacy.supportsForcedToolChoice, isTrue);

      final current = AnthropicModelCapabilities.forModel(
        'claude-sonnet-5-6-20261221',
      );
      expect(current.usesStructuredOutputsV2, isTrue);
      expect(current.supportsForcedToolChoice, isFalse);
    });

    test('an unknown future Claude model gets the conservative shape', () {
      final future = AnthropicModelCapabilities.forModel('claude-opus-7');
      expect(future.acceptsSamplingParameters, isFalse);
      expect(future.supportsForcedToolChoice, isFalse);
    });
  });

  group('stored Anthropic preset migration', () {
    test('moves the retired default and its stock model list forward', () {
      final old = AiProviderConfig(
        id: 'anthropic',
        name: 'Anthropic',
        protocol: AiProtocol.anthropic,
        baseUrl: 'https://api.anthropic.com',
        defaultModel: 'claude-sonnet-4-5',
        fastModel: 'claude-haiku-4-5',
        models: const [
          AiModelInfo(id: 'claude-sonnet-4-5', name: 'Claude Sonnet 4.5'),
          AiModelInfo(id: 'claude-haiku-4-5', name: 'Claude Haiku 4.5'),
        ],
      );

      final migrated = AiProviderPresets.migrateStoredAnthropic(old);
      expect(migrated, isNotNull);
      expect(migrated!.defaultModel, _sonnet56);
      expect(migrated.fastModel, 'claude-haiku-5-5');
      expect(migrated.models.map((model) => model.id), [
        'claude-sonnet-5-6',
        'claude-opus-5-6',
        'claude-haiku-5-5',
        'claude-fable-5-2',
      ]);
    });

    test('leaves a model the user explicitly chose alone', () {
      const current = AiProviderConfig(
        id: 'anthropic',
        name: 'Anthropic',
        protocol: AiProtocol.anthropic,
        baseUrl: 'https://api.anthropic.com',
        defaultModel: 'claude-opus-4-6',
        fastModel: 'claude-haiku-4-5',
      );
      expect(AiProviderPresets.migrateStoredAnthropic(current), isNull);
    });

    test('does not rewrite a custom Anthropic-compatible endpoint', () {
      const custom = AiProviderConfig(
        id: 'custom_anthropic',
        name: 'My gateway',
        protocol: AiProtocol.anthropic,
        baseUrl: 'https://gateway.example.com',
        defaultModel: 'claude-sonnet-4-5',
        fastModel: 'claude-haiku-4-5',
      );
      expect(AiProviderPresets.migrateStoredAnthropic(custom), isNull);
    });
  });

  group('structured schema checks', () {
    const schema = {
      'type': 'object',
      'properties': {
        'summary': {'type': 'string'},
        'count': {'type': 'integer'},
        'items': {
          'type': 'array',
          'items': {'type': 'string'},
        },
      },
      'required': ['summary'],
    };

    test('accepts a matching object', () {
      expect(
        Json.matchesSchema(schema, {
          'summary': 'ok',
          'count': 2,
          'items': ['a'],
        }),
        isTrue,
      );
    });

    test('rejects missing required fields, wrong types, and invalid items', () {
      expect(Json.matchesSchema(schema, {'count': 2}), isFalse);
      expect(Json.matchesSchema(schema, {'summary': 1}), isFalse);
      expect(
        Json.matchesSchema(schema, {
          'summary': 'ok',
          'items': ['a', 3],
        }),
        isFalse,
      );
    });
  });

  group('Anthropic wire compatibility', () {
    late _FakeAnthropicServer server;

    tearDown(() async {
      await server.close();
    });

    test(
      '5.6 capture keeps signed thinking and downgrades a forced tool',
      () async {
        server = await _FakeAnthropicServer.start([_thinkingToolStream()]);
        final provider = AnthropicProvider(_config(server.baseUrl));
        final response = await collectStream(
          provider.stream(
            AiRequest(
              model: _sonnet56,
              messages: [_user()],
              tools: const [_tool],
              toolChoice: AiToolChoice.tool(_toolName),
              temperature: 0.1,
              maxOutputTokens: 1200,
            ),
          ),
        );

        expect(response.finishReason, AiFinishReason.toolCalls);
        expect(response.thinking, 'I will summarize it.');
        expect(response.toolCalls.single.name, _toolName);
        expect(response.toolCalls.single.arguments, {
          'summary': 'A short summary',
        });
        expect(response.contentBlocks, [
          {
            'type': 'thinking',
            'thinking': 'I will summarize it.',
            'signature': 'signed-thinking',
          },
          {'type': 'text', 'text': 'Working on it.'},
          {
            'type': 'tool_use',
            'id': 'toolu_1',
            'name': _toolName,
            'input': {'summary': 'A short summary'},
          },
        ]);

        final body = server.bodies.single;
        expect(body.containsKey('temperature'), isFalse);
        expect(body['tool_choice'], {'type': 'auto'});
        expect(body.containsKey('thinking'), isFalse);
        expect(server.headers.single.containsKey('anthropic-beta'), isFalse);
      },
    );

    test('legacy Claude keeps temperature and forced tool choice', () async {
      server = await _FakeAnthropicServer.start([
        _streamText('legacy answer', model: 'claude-sonnet-4-6'),
      ]);
      final provider = AnthropicProvider(
        _config(server.baseUrl, model: 'claude-sonnet-4-6'),
      );
      await collectStream(
        provider.stream(
          AiRequest(
            model: 'claude-sonnet-4-6',
            messages: [_user()],
            tools: const [_tool],
            toolChoice: AiToolChoice.tool(_toolName),
            temperature: 0.25,
          ),
        ),
      );

      final body = server.bodies.single;
      expect(body['temperature'], 0.25);
      expect(body['tool_choice'], {'type': 'tool', 'name': _toolName});
    });

    test(
      'a tool continuation echoes thinking blocks and uses drop_block',
      () async {
        server = await _FakeAnthropicServer.start([
          _thinkingToolStream(),
          _streamText('done'),
        ]);
        final client = AiClient(
          _config(
            server.baseUrl,
            headers: const {'anthropic-beta': 'interleaved-thinking-beta'},
          ),
        );
        final first = await client.complete(
          AiRequest(
            model: _sonnet56,
            messages: [_user()],
            tools: const [_tool],
            toolChoice: AiToolChoice.tool(_toolName),
            maxOutputTokens: 1200,
          ),
        );
        final call = first.toolCalls.single;

        await client.complete(
          AiRequest(
            model: _sonnet56,
            messages: [
              _user(),
              AiMessage(
                role: AiRole.assistant,
                content: 'Working on it.',
                toolCalls: [call],
                providerContentBlocks: first.contentBlocks,
              ),
              AiMessage(
                role: AiRole.tool,
                toolCallId: call.id,
                toolName: call.name,
                content: '{"summary":"A short summary"}',
              ),
            ],
            tools: const [_tool],
            toolChoice: AiToolChoice.auto,
            maxOutputTokens: 1200,
          ),
        );

        final body = server.bodies[1];
        final replay = (body['messages'] as List)[1] as Map<String, dynamic>;
        expect(replay['content'], first.contentBlocks);
        expect(body['thinking'], {
          'type': 'adaptive',
          'block_binding': {'prefix_mismatch_behavior': 'drop_block'},
        });
        expect(body.containsKey('temperature'), isFalse);
        expect(
          server.headers[1]['anthropic-beta'],
          contains('thinking-binding-controls-2026-08-01'),
        );
        expect(server.headers[1]['anthropic-beta'], contains('interleaved'));
      },
    );

    test(
      'structured extraction uses auto and reports a schema failure',
      () async {
        server = await _FakeAnthropicServer.start([_schemaFailureStream()]);
        final client = AiClient(_config(server.baseUrl));
        final result = await client.extractStructured(
          systemPrompt: 'Summarize carefully.',
          userPrompt: 'Please summarize.',
          toolName: _toolName,
          toolDescription: 'submit a structured summary',
          schema: const {
            'type': 'object',
            'properties': {
              'summary': {'type': 'string'},
            },
            'required': ['summary'],
          },
        );

        expect(result, isNull);
        final body = server.bodies.single;
        expect(body['tool_choice'], {'type': 'auto'});
        expect(body.containsKey('temperature'), isFalse);
        expect(body['system'], contains('必须调用 `$_toolName` 工具'));
      },
    );
  });

  group('provider blocks through the conversation store', () {
    late Directory directory;
    late AppDatabase database;
    late ConversationDao conversations;
    late String conversationId;
    late ContextManager manager;
    final budget = RunBudget(
      maxTurns: 6,
      tokenBudget: 90000,
      deadline: DateTime.now().add(const Duration(minutes: 5)),
      contextWindow: 100000,
      maxOutputTokens: 8000,
    );
    const rawBlocks = [
      {'type': 'thinking', 'thinking': 'remember this', 'signature': 'signed'},
      {
        'type': 'tool_use',
        'id': 'toolu_1',
        'name': _toolName,
        'input': {'summary': 'x'},
      },
    ];

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('opennote_claude_');
      database = await AppDatabase.open(overridePath: directory.path);
      conversations = ConversationDao(database);
      manager = ContextManager(
        conversations: conversations,
        compactor: ContextCompactor(client: () => null),
        settings: () => const AppSettings(),
      );
      conversationId = (await conversations.create(title: 'Claude')).id;
    });

    tearDown(() async {
      await database.close();
      await directory.delete(recursive: true);
    });

    Future<void> addOpenToolTurn({
      String metaKey = 'providerContentBlocks',
    }) async {
      await conversations.append(
        ChatMessage(
          id: 'u1',
          conversationId: conversationId,
          role: MessageRole.user,
          content: 'summarize',
        ),
      );
      await conversations.append(
        ChatMessage(
          id: 'a1',
          conversationId: conversationId,
          role: MessageRole.assistant,
          toolCalls: const [
            ToolCall(
              id: 'toolu_1',
              name: _toolName,
              argumentsJson: '{"summary":"x"}',
            ),
          ],
          meta: {metaKey: rawBlocks},
        ),
      );
      await conversations.append(
        ChatMessage(
          id: 't1',
          conversationId: conversationId,
          role: MessageRole.tool,
          content: '{"summary":"x"}',
          toolCallId: 'toolu_1',
          toolName: _toolName,
        ),
      );
    }

    Future<List<AiMessage>> buildMessages() async {
      final result = await manager.build(
        systemPrompt: 'system',
        conversationId: conversationId,
        requirement: const RequirementSpec(
          goal: 'summarize',
          rewrittenQuery: 'summarize',
        ),
        budget: budget,
      );
      return result.messages;
    }

    test(
      'replays thinking only for the assistant turn awaiting a tool result',
      () async {
        await addOpenToolTurn();
        final messages = await buildMessages();
        final assistant = messages.singleWhere(
          (message) =>
              message.role == AiRole.assistant && message.toolCalls.isNotEmpty,
        );
        expect(assistant.providerContentBlocks, rawBlocks);
      },
    );

    test(
      'still reads provider blocks saved under the old Anthropic key',
      () async {
        await addOpenToolTurn(metaKey: 'anthropicContentBlocks');
        final messages = await buildMessages();
        final assistant = messages.singleWhere(
          (message) =>
              message.role == AiRole.assistant && message.toolCalls.isNotEmpty,
        );
        expect(assistant.providerContentBlocks, rawBlocks);
      },
    );

    test('drops old thinking blocks after the turn is complete', () async {
      await addOpenToolTurn();
      await conversations.append(
        ChatMessage(
          id: 'a2',
          conversationId: conversationId,
          role: MessageRole.assistant,
          content: 'final answer',
        ),
      );
      await conversations.append(
        ChatMessage(
          id: 'u2',
          conversationId: conversationId,
          role: MessageRole.user,
          content: 'next question',
        ),
      );

      final messages = await buildMessages();
      expect(
        messages.where((message) => message.providerContentBlocks.isNotEmpty),
        isEmpty,
      );
    });
  });
}
