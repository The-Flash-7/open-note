// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/agent/context/requirement_rewriter.dart';
import 'package:open_note/ai/ai_client.dart';
import 'package:open_note/ai/models.dart';
import 'package:open_note/core/cancellation.dart';
import 'package:open_note/domain/ai_provider.dart';
import 'package:open_note/domain/tool_call.dart';

class _ScriptedClient extends AiClient {
  _ScriptedClient(super.config, this.answer);

  final AiResponse Function(AiRequest request) answer;
  final List<AiRequest> completeRequests = [];

  @override
  Future<AiResponse> complete(
    AiRequest request, {
    CancellationToken? cancellationToken,
  }) async {
    completeRequests.add(request);
    return answer(request);
  }

  @override
  Stream<AiStreamEvent> stream(
    AiRequest request, {
    CancellationToken? cancellationToken,
  }) {
    throw StateError('The first-turn router must use complete(), not stream()');
  }
}

AiProviderConfig _config() => const AiProviderConfig(
  id: 'test',
  name: 'Test',
  protocol: AiProtocol.openaiCompatible,
  baseUrl: 'https://api.example.com/v1',
  apiKey: 'test-key',
  defaultModel: 'main-model',
  fastModel: 'fast-model',
);

AiResponse _decision(Map<String, Object?> value) => AiResponse(
  text: '',
  toolCalls: [
    ToolCall(
      id: 'call-1',
      name: 'submit_first_turn_decision',
      argumentsJson: jsonEncode(value),
    ),
  ],
  finishReason: AiFinishReason.toolCalls,
);

Map<String, Object?> _requirement({String goal = '整理笔记'}) => {
  'goal': goal,
  'rewrittenQuery': '$goal 的完整请求',
  'language': 'zh',
  'needsClarification': false,
  'risk': 'low',
};

void main() {
  test('chat reply is produced in one call with persona and memory', () async {
    final client = _ScriptedClient(
      _config(),
      (_) => _decision({'intent': 'chat', 'reply': '哥哥，你好呀～茜茜在呢！'}),
    );

    final result = await RequirementRewriter(client: () => client)
        .rewriteFirstTurn(
          userMessage: '你好呀',
          profilePrompt: '你是温柔而简洁的通用助手。',
          customInstructions: '回答要简洁，不要使用表情符号。',
          memoryBlock: '- 用户希望被称呼为「哥哥」。',
        );

    expect(result?.isChat, isTrue);
    expect(result?.reply, '哥哥，你好呀～茜茜在呢！');
    expect(client.completeRequests, hasLength(1));
    final request = client.completeRequests.single;
    expect(request.model, 'fast-model');
    expect(request.toolChoice.name, 'submit_first_turn_decision');
    expect(request.messages.first.content, contains('温柔而简洁的通用助手'));
    expect(request.messages.first.content, contains('不要使用表情符号'));
    expect(request.messages.last.content, contains('称呼为「哥哥」'));
  });

  test(
    'task decision already carries the requirement, without a second call',
    () async {
      final client = _ScriptedClient(
        _config(),
        (_) => _decision({
          'intent': 'task',
          'requirement': _requirement(goal: '总结当前笔记'),
        }),
      );

      final result = await RequirementRewriter(client: () => client)
          .rewriteFirstTurn(
            userMessage: '你好，帮我总结一下当前笔记',
            profilePrompt: '',
            customInstructions: '',
            memoryBlock: '',
          );

      expect(result?.isChat, isFalse);
      expect(result?.requirement?.goal, '总结当前笔记');
      expect(result?.requirement?.rewrittenQuery, '总结当前笔记 的完整请求');
      expect(client.completeRequests, hasLength(1));
    },
  );

  test(
    'malformed or uncertain decisions fall back to the normal path',
    () async {
      Future<FirstTurnDecision?> run(Map<String, Object?> value) {
        final client = _ScriptedClient(_config(), (_) => _decision(value));
        return RequirementRewriter(client: () => client).rewriteFirstTurn(
          userMessage: '你好呀',
          profilePrompt: '',
          customInstructions: '',
          memoryBlock: '',
        );
      }

      expect(await run({'intent': 'chat', 'reply': '   '}), isNull);
      expect(await run({'intent': 'task'}), isNull);
      expect(await run({'intent': 'unknown', 'reply': '你好'}), isNull);
    },
  );
}
