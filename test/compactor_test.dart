// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/agent/context/compactor.dart';
import 'package:open_note/agent/harness/agent_types.dart';
import 'package:open_note/ai/ai_client.dart';
import 'package:open_note/ai/models.dart';
import 'package:open_note/core/cancellation.dart';
import 'package:open_note/domain/ai_provider.dart';
import 'package:open_note/domain/tool_call.dart';

/// Records the request the compactor builds and answers it with a canned tool
/// call, so the model's output budget can be asserted without a network.
class _ScriptedClient extends AiClient {
  _ScriptedClient(super.config, {required this.reply});

  final AiResponse Function(AiRequest request) reply;
  AiRequest? lastRequest;

  @override
  Future<AiResponse> complete(
    AiRequest request, {
    CancellationToken? cancellationToken,
  }) async {
    lastRequest = request;
    return reply(request);
  }
}

AiResponse _toolCallAnswer(String argumentsJson) => AiResponse(
  text: '',
  toolCalls: [
    ToolCall(
      id: 'call-1',
      name: 'submit_context_summary',
      argumentsJson: argumentsJson,
    ),
  ],
  finishReason: AiFinishReason.toolCalls,
);

AiProviderConfig _config({
  String defaultModel = 'chat-model',
  String? fastModel = 'fast-model',
  List<AiModelInfo> models = const [],
  int maxOutputTokens = 2048,
}) => AiProviderConfig(
  id: 'test',
  name: 'Test',
  protocol: AiProtocol.openaiCompatible,
  baseUrl: 'https://api.example.com/v1',
  apiKey: 'test-key',
  defaultModel: defaultModel,
  fastModel: fastModel,
  models: models,
  maxOutputTokens: maxOutputTokens,
);

List<AiMessage> _messages() => [
  const AiMessage(role: AiRole.user, content: '给笔记库加一个每周回顾功能，先聊方案。'),
  const AiMessage(role: AiRole.assistant, content: '拆成取数、聚类、抽取、成文四块。'),
];

const _requirement = RequirementSpec(
  goal: '设计每周回顾功能',
  rewrittenQuery: '设计每周回顾功能',
  constraints: ['不引入新依赖'],
);

void main() {
  group('compaction model budget', () {
    test('asks for the model output budget, not a fixed 2000', () async {
      final client = _ScriptedClient(
        _config(
          models: const [AiModelInfo(id: 'fast-model', maxOutputTokens: 6144)],
        ),
        reply: (_) => _toolCallAnswer(
          '{"summary":"围绕每周回顾的取数与聚类展开。","decisions":["不引入向量聚类"]}',
        ),
      );
      final summary = await ContextCompactor(
        client: () => client,
      ).compact(messages: _messages(), requirement: _requirement);

      expect(client.lastRequest?.model, 'fast-model');
      expect(client.lastRequest?.maxOutputTokens, 6144);
      expect(summary, contains('不引入向量聚类'));
      expect(summary, isNot(contains('用户要点')));
    });

    test('falls back to the provider budget for an undeclared model', () async {
      final client = _ScriptedClient(
        _config(maxOutputTokens: 4096),
        reply: (_) => _toolCallAnswer('{"summary":"方案已经收敛。"}'),
      );
      await ContextCompactor(client: () => client).compact(
        messages: _messages(),
        requirement: _requirement,
        maxTranscriptTokens: 8000,
      );

      expect(client.lastRequest?.maxOutputTokens, 4096);
    });

    test('truncated output is a failure, not a summary', () async {
      // What the endpoint really returns when the budget runs out mid-JSON.
      final client = _ScriptedClient(
        _config(),
        reply: (_) => const AiResponse(
          text: '',
          toolCalls: [
            ToolCall(
              id: 'call-1',
              name: 'submit_context_summary',
              argumentsJson: '{"summary": "围绕每周回顾的取数与',
            ),
          ],
          finishReason: AiFinishReason.length,
        ),
      );
      final summary = await ContextCompactor(
        client: () => client,
      ).compact(messages: _messages(), requirement: _requirement);

      expect(summary, contains('设计每周回顾功能'));
      expect(summary, isNot(contains('围绕每周回顾的取数与')));
    });

    test('a model answer with no usable body still falls back', () async {
      final client = _ScriptedClient(
        _config(),
        reply: (_) => _toolCallAnswer('{"summary":""}'),
      );
      final summary = await ContextCompactor(
        client: () => client,
      ).compact(messages: _messages(), requirement: _requirement);

      expect(summary, contains('用户要点'));
    });
  });
}
