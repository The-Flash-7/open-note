// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/ai/ai_client.dart';
import 'package:open_note/ai/models.dart';
import 'package:open_note/ai/openai_model_capabilities.dart';
import 'package:open_note/ai/openai_provider.dart';
import 'package:open_note/core/json.dart';
import 'package:open_note/domain/ai_provider.dart';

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

AiProviderConfig _responsesConfig(
  String baseUrl, {
  String model = 'gpt-6.2-sol',
}) => AiProviderConfig(
  id: 'test-openai',
  name: 'Test OpenAI',
  protocol: AiProtocol.openAiResponses,
  baseUrl: baseUrl,
  apiKey: 'test-key',
  defaultModel: model,
  fastModel: model,
  models: [
    AiModelInfo(
      id: model,
      contextWindow: 1050000,
      maxOutputTokens: 128000,
      supportsVision: true,
      supportsReasoning: true,
    ),
  ],
);

AiProviderConfig _chatConfig(String baseUrl, {required String model}) =>
    AiProviderConfig(
      id: 'test-openai-chat',
      name: 'Test OpenAI Chat',
      protocol: AiProtocol.openaiCompatible,
      baseUrl: baseUrl,
      apiKey: 'test-key',
      defaultModel: model,
      fastModel: model,
    );

String _sse(Map<String, Object?> event) =>
    'event: ${event['type']}\ndata: ${jsonEncode(event)}\n\n';

/// A small Responses stream with a reasoning item, a text item, and (when
/// requested) one function call. The final response mirrors the completed
/// items exactly as the real API would.
String _responsesStream({String text = 'Working on it.', bool tool = true}) {
  final reasoning = <String, Object?>{
    'id': 'rs_1',
    'type': 'reasoning',
    'summary': [
      {'type': 'summary_text', 'text': 'I will summarize.'},
    ],
    'encrypted_content': 'encrypted-reasoning',
    'status': 'completed',
  };
  final message = <String, Object?>{
    'id': 'msg_1',
    'type': 'message',
    'role': 'assistant',
    'status': 'completed',
    'content': [
      {'type': 'output_text', 'text': text, 'annotations': <Object?>[]},
    ],
  };
  final functionCall = <String, Object?>{
    'id': 'fc_1',
    'type': 'function_call',
    'call_id': 'call_1',
    'name': _toolName,
    'arguments': '{"summary":"A short summary"}',
    'status': 'completed',
  };
  final output = <Map<String, Object?>>[
    reasoning,
    message,
    if (tool) functionCall,
  ];
  final events = <Map<String, Object?>>[
    {
      'type': 'response.created',
      'sequence_number': 0,
      'response': {'id': 'resp_1', 'status': 'in_progress'},
    },
    {
      'type': 'response.output_item.added',
      'output_index': 0,
      'item': {
        'id': 'rs_1',
        'type': 'reasoning',
        'summary': <Object?>[],
        'status': 'in_progress',
      },
    },
    {
      'type': 'response.reasoning_summary_text.delta',
      'output_index': 0,
      'item_id': 'rs_1',
      'summary_index': 0,
      'delta': 'I will summarize.',
    },
    {
      'type': 'response.output_item.added',
      'output_index': 1,
      'item': {
        'id': 'msg_1',
        'type': 'message',
        'role': 'assistant',
        'status': 'in_progress',
        'content': <Object?>[],
      },
    },
    {
      'type': 'response.output_text.delta',
      'output_index': 1,
      'item_id': 'msg_1',
      'content_index': 0,
      'delta': text,
    },
    if (tool) ...<Map<String, Object?>>[
      {
        'type': 'response.output_item.added',
        'output_index': 2,
        'item': {
          'id': 'fc_1',
          'type': 'function_call',
          'call_id': 'call_1',
          'name': _toolName,
          'arguments': '',
          'status': 'in_progress',
        },
      },
      {
        'type': 'response.function_call_arguments.delta',
        'output_index': 2,
        'item_id': 'fc_1',
        'delta': '{"summary":',
      },
      {
        'type': 'response.function_call_arguments.delta',
        'output_index': 2,
        'item_id': 'fc_1',
        'delta': '"A short summary"}',
      },
      {
        'type': 'response.function_call_arguments.done',
        'output_index': 2,
        'item_id': 'fc_1',
        'arguments': '{"summary":"A short summary"}',
      },
    ],
    for (var i = 0; i < output.length; i++)
      {
        'type': 'response.output_item.done',
        'output_index': i,
        'item': output[i],
      },
    {
      'type': 'response.completed',
      'sequence_number': 20,
      'response': {
        'id': 'resp_1',
        'object': 'response',
        'status': 'completed',
        'output': output,
        'incomplete_details': null,
        'error': null,
        'usage': {
          'input_tokens': 100,
          'input_tokens_details': {'cached_tokens': 20},
          'output_tokens': 30,
          'output_tokens_details': {'reasoning_tokens': 10},
          'total_tokens': 130,
        },
      },
    },
  ];
  return events.map(_sse).join();
}

String _chatStream(String text) {
  final events = <Map<String, Object?>>[
    {
      'choices': [
        {
          'index': 0,
          'delta': {'role': 'assistant', 'content': text},
          'finish_reason': null,
        },
      ],
      'usage': {
        'prompt_tokens': 10,
        'completion_tokens': 5,
        'total_tokens': 15,
      },
    },
    {
      'choices': [
        {'index': 0, 'delta': <String, Object?>{}, 'finish_reason': 'stop'},
      ],
    },
  ];
  return '${events.map((event) => 'data: ${jsonEncode(event)}\n\n').join()}data: [DONE]\n\n';
}

class _FakeServer {
  _FakeServer._(this._server, this._responses);

  final HttpServer _server;
  final Queue<String> _responses;
  final List<Map<String, dynamic>> bodies = [];
  final List<String> paths = [];

  String get baseUrl => 'http://127.0.0.1:${_server.port}';

  static Future<_FakeServer> start(List<String> responses) async {
    final server = _FakeServer._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      Queue.of(responses),
    );
    server._server.listen(server._handle);
    return server;
  }

  Future<void> _handle(HttpRequest request) async {
    final raw = await utf8.decoder.bind(request).join();
    bodies.add(Json.asMap(jsonDecode(raw)));
    paths.add(request.uri.path);
    final response = _responses.isEmpty
        ? _chatStream('fallback')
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
  group('OpenAI model capabilities', () {
    test('the preset exposes the four chosen models', () {
      final preset = AiProviderPresets.openAi();
      expect(preset.protocol, AiProtocol.openAiResponses);
      expect(preset.defaultModel, 'gpt-6.2-sol');
      expect(preset.fastModel, 'gpt-6.1-terra');
      expect(preset.models.map((model) => model.id), [
        'gpt-6.2-sol',
        'gpt-6.1-terra',
        'gpt-6-luna',
        'gpt-6.3-astra',
      ]);
      for (final model in preset.models) {
        expect(model.contextWindow, 1050000);
        expect(model.maxOutputTokens, 128000);
        expect(model.supportsVision, isTrue);
        expect(model.supportsReasoning, isTrue);
      }
    });

    test('covers the active model families with the right request shape', () {
      const expected = <String, (bool, bool, OpenAiChatToolSupport)>{
        'gpt-6.3-astra': (false, true, OpenAiChatToolSupport.responsesOnly),
        'gpt-6.2-astra': (false, true, OpenAiChatToolSupport.responsesOnly),
        'gpt-6.2-sol': (false, true, OpenAiChatToolSupport.responsesOnly),
        'gpt-6.1-sol': (false, true, OpenAiChatToolSupport.responsesOnly),
        'gpt-6.1-terra': (false, true, OpenAiChatToolSupport.responsesOnly),
        'gpt-6-sol': (false, true, OpenAiChatToolSupport.requiresNoReasoning),
        'gpt-6-luna': (false, true, OpenAiChatToolSupport.requiresNoReasoning),
        'gpt-5.6-sol': (false, true, OpenAiChatToolSupport.requiresNoReasoning),
        'gpt-5.6-terra': (
          false,
          true,
          OpenAiChatToolSupport.requiresNoReasoning,
        ),
        'gpt-5.6-luna': (
          false,
          true,
          OpenAiChatToolSupport.requiresNoReasoning,
        ),
        'gpt-5.6': (false, true, OpenAiChatToolSupport.requiresNoReasoning),
        'gpt-5.5': (false, true, OpenAiChatToolSupport.requiresNoReasoning),
        'gpt-5.4': (false, true, OpenAiChatToolSupport.requiresNoReasoning),
      };
      for (final entry in expected.entries) {
        final capabilities = OpenAiModelCapabilities.forModel(entry.key);
        expect(
          (
            capabilities.acceptsSamplingParameters,
            capabilities.usesMaxCompletionTokens,
            capabilities.chatTools,
          ),
          entry.value,
          reason: entry.key,
        );
        expect(capabilities.supportsReasoningSummary, isTrue);
      }
    });

    test(
      'dated snapshots keep family rules; unknown vendors keep the old shape',
      () {
        final snapshot = OpenAiModelCapabilities.forModel(
          'gpt-6.2-sol-2026-11-17',
        );
        expect(snapshot.chatTools, OpenAiChatToolSupport.responsesOnly);
        expect(snapshot.acceptsSamplingParameters, isFalse);

        final future = OpenAiModelCapabilities.forModel('gpt-6.9-unknown');
        expect(future.chatTools, OpenAiChatToolSupport.responsesOnly);
        expect(future.usesMaxCompletionTokens, isTrue);

        final legacy = OpenAiModelCapabilities.forModel('gpt-4.1');
        expect(legacy.acceptsSamplingParameters, isTrue);
        expect(legacy.usesMaxCompletionTokens, isFalse);

        final compatible = OpenAiModelCapabilities.forModel('deepseek-flash');
        expect(compatible.acceptsSamplingParameters, isTrue);
        expect(compatible.chatTools, OpenAiChatToolSupport.supported);
      },
    );
  });

  group('OpenAI preset migration', () {
    test('moves the retired Chat Completions preset to Responses', () {
      const old = AiProviderConfig(
        id: 'openai',
        name: 'OpenAI',
        protocol: AiProtocol.openaiCompatible,
        baseUrl: 'https://api.openai.com',
        defaultModel: 'gpt-5.1',
        fastModel: 'gpt-5-mini',
        models: [
          AiModelInfo(id: 'gpt-5.1', name: 'GPT-5.1'),
          AiModelInfo(id: 'gpt-5-mini', name: 'GPT-5 mini'),
        ],
      );

      final migrated = AiProviderPresets.migrateStoredOpenAi(old);
      expect(migrated, isNotNull);
      expect(migrated!.protocol, AiProtocol.openAiResponses);
      expect(migrated.defaultModel, 'gpt-6.2-sol');
      expect(migrated.fastModel, 'gpt-6.1-terra');
      expect(migrated.models.map((model) => model.id), [
        'gpt-6.2-sol',
        'gpt-6.1-terra',
        'gpt-6-luna',
        'gpt-6.3-astra',
      ]);
    });

    test('leaves a deliberately chosen model and a custom endpoint alone', () {
      const chosen = AiProviderConfig(
        id: 'openai',
        name: 'OpenAI',
        protocol: AiProtocol.openaiCompatible,
        baseUrl: 'https://api.openai.com',
        defaultModel: 'gpt-5.4',
      );
      expect(AiProviderPresets.migrateStoredOpenAi(chosen), isNull);

      const custom = AiProviderConfig(
        id: 'openai',
        name: 'Gateway',
        protocol: AiProtocol.openaiCompatible,
        baseUrl: 'https://gateway.example.com',
        defaultModel: 'gpt-5.1',
        fastModel: 'gpt-5-mini',
      );
      expect(AiProviderPresets.migrateStoredOpenAi(custom), isNull);
    });

    test('derives the native Responses URL from a bare or v1 base', () {
      const bare = AiProviderConfig(
        id: 'openai',
        name: 'OpenAI',
        protocol: AiProtocol.openAiResponses,
        baseUrl: 'https://api.openai.com',
        defaultModel: 'gpt-6.2-sol',
      );
      expect(bare.responsesUrl, 'https://api.openai.com/v1/responses');

      const withSlash = AiProviderConfig(
        id: 'openai',
        name: 'OpenAI',
        protocol: AiProtocol.openAiResponses,
        baseUrl: 'https://api.openai.com/v1/responses',
        defaultModel: 'gpt-6.2-sol',
      );
      expect(withSlash.responsesUrl, 'https://api.openai.com/v1/responses');
    });
  });

  group('OpenAI Responses wire compatibility', () {
    test(
      'adapts GPT-6.2 and captures reasoning plus streamed tool calls',
      () async {
        final server = await _FakeServer.start([_responsesStream()]);
        addTearDown(server.close);
        final client = AiClient(_responsesConfig(server.baseUrl));

        final response = await client.complete(
          AiRequest(
            model: 'gpt-6.2-sol',
            messages: const [
              AiMessage(role: AiRole.system, content: 'Be careful.'),
              AiMessage(role: AiRole.user, content: 'Summarize'),
            ],
            tools: const [_tool],
            toolChoice: AiToolChoice.tool(_toolName),
            temperature: 0.1,
            maxOutputTokens: 1200,
          ),
        );

        expect(server.paths.single, '/v1/responses');
        final body = server.bodies.single;
        expect(body.containsKey('temperature'), isFalse);
        expect(body.containsKey('max_tokens'), isFalse);
        expect(body['max_output_tokens'], 1200);
        expect(body['store'], isFalse);
        expect(body['include'], ['reasoning.encrypted_content']);
        expect(body['reasoning'], {'summary': 'auto'});
        expect(body['instructions'], 'Be careful.');
        expect(body['input'], [
          {'role': 'user', 'content': 'Summarize'},
        ]);
        expect(body['tool_choice'], {'type': 'function', 'name': _toolName});
        final tools = body['tools'] as List;
        expect(tools.single, {
          'type': 'function',
          'name': _toolName,
          'description': 'submit a structured summary',
          'parameters': _tool.inputSchema,
          'strict': false,
        });

        expect(response.text, 'Working on it.');
        expect(response.thinking, 'I will summarize.');
        expect(response.finishReason, AiFinishReason.toolCalls);
        expect(response.toolCalls.single.id, 'call_1');
        expect(response.toolCalls.single.name, _toolName);
        expect(response.toolCalls.single.arguments, {
          'summary': 'A short summary',
        });
        expect(response.usage.promptTokens, 100);
        expect(response.usage.completionTokens, 30);
        expect(response.usage.cachedTokens, 20);
        expect(response.usage.reasoningTokens, 10);
        expect(response.contentBlocks.map((item) => item['type']), [
          'reasoning',
          'message',
          'function_call',
        ]);
        expect(
          response.contentBlocks.first['encrypted_content'],
          'encrypted-reasoning',
        );
      },
    );

    test(
      'a tool continuation replays all output items before tool output',
      () async {
        final server = await _FakeServer.start([
          _responsesStream(),
          _responsesStream(text: 'Done.', tool: false),
        ]);
        addTearDown(server.close);
        final client = AiClient(_responsesConfig(server.baseUrl));

        final first = await client.complete(
          AiRequest(
            model: 'gpt-6.2-sol',
            messages: const [
              AiMessage(role: AiRole.user, content: 'Summarize'),
            ],
            tools: const [_tool],
            toolChoice: AiToolChoice.tool(_toolName),
            maxOutputTokens: 1200,
          ),
        );
        final call = first.toolCalls.single;
        final second = await client.complete(
          AiRequest(
            model: 'gpt-6.2-sol',
            messages: [
              const AiMessage(role: AiRole.user, content: 'Summarize'),
              AiMessage(
                role: AiRole.assistant,
                content: first.text,
                toolCalls: first.toolCalls,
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
            maxOutputTokens: 1200,
          ),
        );

        expect(second.text, 'Done.');
        final input = (server.bodies[1]['input'] as List)
            .map(Json.asMap)
            .toList();
        expect(input.map((item) => item['type'] ?? item['role']), [
          'user',
          'reasoning',
          'message',
          'function_call',
          'function_call_output',
        ]);
        expect(input[1]['encrypted_content'], 'encrypted-reasoning');
        expect(input[3]['call_id'], 'call_1');
        expect(input[3]['id'], 'fc_1');
        expect(input[4], {
          'type': 'function_call_output',
          'call_id': 'call_1',
          'output': '{"summary":"A short summary"}',
        });
        expect(
          input.where((item) => item['type'] == 'function_call').length,
          1,
        );
      },
    );
  });

  group('Chat Completions capability adaptation', () {
    test(
      'GPT-5.4 omits temperature and disables reasoning for tools',
      () async {
        final server = await _FakeServer.start([_chatStream('ok')]);
        addTearDown(server.close);
        final provider = OpenAiCompatibleProvider(
          _chatConfig(server.baseUrl, model: 'gpt-5.4'),
        );

        await collectStream(
          provider.stream(
            AiRequest(
              model: 'gpt-5.4',
              messages: const [AiMessage(role: AiRole.user, content: 'Hello')],
              tools: const [_tool],
              temperature: 0.7,
              maxOutputTokens: 500,
            ),
          ),
        );

        expect(server.paths.single, '/v1/chat/completions');
        final body = server.bodies.single;
        expect(body.containsKey('temperature'), isFalse);
        expect(body['max_completion_tokens'], 500);
        expect(body.containsKey('max_tokens'), isFalse);
        expect(body['reasoning_effort'], 'none');
      },
    );

    test(
      'GPT-6.2 Sol rejects Chat-Completions tools before the network',
      () async {
        final server = await _FakeServer.start(const []);
        addTearDown(server.close);
        final provider = OpenAiCompatibleProvider(
          _chatConfig(server.baseUrl, model: 'gpt-6.2-sol'),
        );

        final events = await provider
            .stream(
              AiRequest(
                model: 'gpt-6.2-sol',
                messages: const [
                  AiMessage(role: AiRole.user, content: 'Hello'),
                ],
                tools: const [_tool],
              ),
            )
            .toList();

        expect(events.whereType<AiError>().single.code, 'responses_required');
        expect(server.bodies, isEmpty);
      },
    );

    test('legacy GPT-4.1 keeps temperature and the old token field', () async {
      final server = await _FakeServer.start([_chatStream('ok')]);
      addTearDown(server.close);
      final provider = OpenAiCompatibleProvider(
        _chatConfig(server.baseUrl, model: 'gpt-4.1'),
      );

      await collectStream(
        provider.stream(
          AiRequest(
            model: 'gpt-4.1',
            messages: const [AiMessage(role: AiRole.user, content: 'Hello')],
            tools: const [_tool],
            temperature: 0.2,
            maxOutputTokens: 500,
          ),
        ),
      );

      final body = server.bodies.single;
      expect(body['temperature'], 0.2);
      expect(body['max_tokens'], 500);
      expect(body.containsKey('max_completion_tokens'), isFalse);
      expect(body.containsKey('reasoning_effort'), isFalse);
    });
  });
}
