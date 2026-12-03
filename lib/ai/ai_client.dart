// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:async';
import 'dart:convert';

import '../core/cancellation.dart';
import '../core/json.dart';
import '../domain/ai_provider.dart';
import 'anthropic_provider.dart';
import 'models.dart';
import 'openai_provider.dart';
import 'provider.dart';
import 'tool_call_accumulator.dart';

/// A configured provider facade. One instance per request configuration keeps
/// multi-provider usage and tests straightforward.
class AiClient {
  AiClient(this.config);

  final AiProviderConfig config;

  late final AiProvider provider = switch (config.protocol) {
    AiProtocol.anthropic => AnthropicProvider(config),
    _ => OpenAiCompatibleProvider(config),
  };

  Stream<AiStreamEvent> stream(
    AiRequest request, {
    CancellationToken? cancellationToken,
  }) {
    return provider.stream(request, cancellationToken: cancellationToken);
  }

  /// Non-streaming convenience used by internal structured tasks. It still
  /// uses the streaming endpoint so providers expose tool deltas uniformly.
  Future<AiResponse> complete(
    AiRequest request, {
    CancellationToken? cancellationToken,
  }) async {
    final textBuffer = StringBuffer();
    final thinkingBuffer = StringBuffer();
    final accumulator = ToolCallAccumulator();
    var usage = const AiUsage();
    var finishReason = AiFinishReason.stop;

    await for (final event in stream(
      request,
      cancellationToken: cancellationToken,
    )) {
      switch (event) {
        case AiTextDelta():
          textBuffer.write(event.text);
          break;
        case AiThinkingDelta():
          thinkingBuffer.write(event.text);
          break;
        case AiToolCallDelta():
          accumulator.add(event);
          break;
        case AiUsageEvent():
          usage = usage.merge(event.usage);
          break;
        case AiDone():
          finishReason = event.finishReason;
          usage = usage.merge(event.usage);
          break;
        case AiError():
          throw AiProviderException(
            event.message,
            statusCode: event.statusCode,
            code: event.code,
          );
      }
    }

    return AiResponse(
      text: textBuffer.toString(),
      thinking: thinkingBuffer.toString(),
      toolCalls: accumulator.build(),
      usage: usage,
      finishReason: finishReason,
    );
  }

  /// Forces one tool call to obtain a structured object. This is the harness's
  /// replacement for "please answer in JSON" prompting.
  Future<Map<String, dynamic>?> extractStructured({
    required String systemPrompt,
    required String userPrompt,
    required String toolName,
    required String toolDescription,
    required Map<String, Object?> schema,
    String? model,
    double temperature = 0.1,
    int? maxOutputTokens,
    CancellationToken? cancellationToken,
  }) async {
    final request = AiRequest(
      model: model ?? config.fastModel ?? config.defaultModel,
      messages: [
        AiMessage(role: AiRole.system, content: systemPrompt),
        AiMessage(role: AiRole.user, content: userPrompt),
      ],
      tools: [
        AiToolDefinition(
          name: toolName,
          description: toolDescription,
          inputSchema: schema,
        ),
      ],
      toolChoice: AiToolChoice.tool(toolName),
      temperature: temperature,
      maxOutputTokens: maxOutputTokens ?? 2000,
    );

    final response = await complete(
      request,
      cancellationToken: cancellationToken,
    );
    // A body that hit the output cap is not a structured answer: a forced tool
    // call keeps its JSON cut in half, and the parse either throws or yields a
    // fragment. Report "no result" so the caller takes an explicit fallback
    // instead of persisting a truncated object.
    if (response.finishReason == AiFinishReason.length) return null;
    if (response.toolCalls.isNotEmpty) {
      return response.toolCalls.first.arguments;
    }
    // Last-resort fallback for providers that ignore tool_choice.
    return Json.looseObject(response.text);
  }

  Future<List<AiModelInfo>> fetchModels() => provider.fetchModels();

  Future<bool> testConnection() => provider.testConnection();
}

/// Maps a provider's streamed text into a single response. Kept as a free
/// function for tests and for sub-agents that need a compact API.
Future<AiResponse> collectStream(Stream<AiStreamEvent> stream) async {
  final textBuffer = StringBuffer();
  final thinkingBuffer = StringBuffer();
  final accumulator = ToolCallAccumulator();
  var usage = const AiUsage();
  var finish = AiFinishReason.stop;
  await for (final event in stream) {
    switch (event) {
      case AiTextDelta():
        textBuffer.write(event.text);
        break;
      case AiThinkingDelta():
        thinkingBuffer.write(event.text);
        break;
      case AiToolCallDelta():
        accumulator.add(event);
        break;
      case AiUsageEvent():
        usage = usage.merge(event.usage);
        break;
      case AiDone():
        finish = event.finishReason;
        usage = usage.merge(event.usage);
        break;
      case AiError():
        throw AiProviderException(event.message, code: event.code);
    }
  }
  return AiResponse(
    text: textBuffer.toString(),
    thinking: thinkingBuffer.toString(),
    toolCalls: accumulator.build(),
    usage: usage,
    finishReason: finish,
  );
}

/// Convenience for tests: turns a tool result into provider JSON.
String toolResultJson(Object? value) {
  if (value is String) return value;
  return jsonEncode(value);
}
