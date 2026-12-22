// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import '../core/json.dart';
import '../domain/tool_call.dart';

enum AiRole { system, user, assistant, tool }

class AiMessage {
  const AiMessage({
    required this.role,
    this.content = '',
    this.toolCalls = const [],
    this.toolCallId,
    this.toolName,
    this.images = const [],
    this.providerContentBlocks = const [],
  });

  final AiRole role;
  final String content;
  final List<ToolCall> toolCalls;
  final String? toolCallId;
  final String? toolName;
  final List<String> images;

  /// Raw assistant output items from providers that require their exact
  /// replay: Anthropic signed thinking blocks or OpenAI Responses reasoning
  /// items.
  ///
  /// This is only attached to the assistant turn that still has pending tool
  /// results. Historical provider items are intentionally not replayed after
  /// the turn is finished: Anthropic permits omitting its thinking blocks and
  /// OpenAI Responses can continue from reconstructed messages and tools. This
  /// also keeps a rewritten conversation prefix from invalidating the request.
  final List<Map<String, Object?>> providerContentBlocks;

  Map<String, Object?> toOpenAiJson() {
    if (role == AiRole.tool) {
      return {'role': 'tool', 'tool_call_id': toolCallId, 'content': content};
    }
    if (toolCalls.isNotEmpty) {
      return {
        'role': 'assistant',
        'content': content.isEmpty ? null : content,
        'tool_calls': toolCalls
            .map(
              (call) => {
                'id': call.id,
                'type': 'function',
                'function': {
                  'name': call.name,
                  'arguments': call.argumentsJson,
                },
              },
            )
            .toList(),
      };
    }
    return {'role': role.name, 'content': content};
  }

  Map<String, Object?> toAnthropicJson() {
    if (role == AiRole.tool) {
      return {
        'role': 'user',
        'content': [
          {
            'type': 'tool_result',
            'tool_use_id': toolCallId,
            'content': content,
          },
        ],
      };
    }
    if (role == AiRole.assistant) {
      if (providerContentBlocks.isNotEmpty) {
        return {'role': 'assistant', 'content': providerContentBlocks};
      }
      final blocks = <Map<String, Object?>>[];
      if (content.isNotEmpty) {
        blocks.add({'type': 'text', 'text': content});
      }
      for (final call in toolCalls) {
        blocks.add({
          'type': 'tool_use',
          'id': call.id,
          'name': call.name,
          'input': call.arguments,
        });
      }
      return {'role': 'assistant', 'content': blocks.isEmpty ? '' : blocks};
    }
    return {'role': role.name, 'content': content};
  }
}

class AiToolDefinition {
  const AiToolDefinition({
    required this.name,
    required this.description,
    required this.inputSchema,
  });

  final String name;
  final String description;
  final Map<String, Object?> inputSchema;

  Map<String, Object?> toOpenAiJson() => {
    'type': 'function',
    'function': {
      'name': name,
      'description': description,
      'parameters': inputSchema,
    },
  };

  Map<String, Object?> toAnthropicJson() => {
    'name': name,
    'description': description,
    'input_schema': inputSchema,
  };
}

enum AiToolChoiceMode { auto, none, required, specific }

class AiToolChoice {
  const AiToolChoice({this.mode = AiToolChoiceMode.auto, this.name});

  final AiToolChoiceMode mode;
  final String? name;

  static const auto = AiToolChoice();
  static const none = AiToolChoice(mode: AiToolChoiceMode.none);
  static const required = AiToolChoice(mode: AiToolChoiceMode.required);
  static AiToolChoice tool(String name) =>
      AiToolChoice(mode: AiToolChoiceMode.specific, name: name);
}

class AiRequest {
  const AiRequest({
    required this.model,
    required this.messages,
    this.tools = const [],
    this.toolChoice = AiToolChoice.auto,
    this.temperature = 0.7,
    this.maxOutputTokens,
    this.extraBody = const {},
  });

  final String model;
  final List<AiMessage> messages;
  final List<AiToolDefinition> tools;
  final AiToolChoice toolChoice;
  final double temperature;
  final int? maxOutputTokens;
  final Map<String, Object?> extraBody;
}

enum AiFinishReason {
  stop,
  length,
  toolCalls,
  contentFilter,
  schemaFailed,
  error,
  cancelled,
}

class AiUsage {
  const AiUsage({
    this.promptTokens = 0,
    this.completionTokens = 0,
    this.totalTokens = 0,
    this.cachedTokens = 0,
    this.reasoningTokens = 0,
  });

  final int promptTokens;
  final int completionTokens;
  final int totalTokens;
  final int cachedTokens;
  final int reasoningTokens;

  AiUsage merge(AiUsage? other) {
    if (other == null) return this;
    return AiUsage(
      promptTokens: other.promptTokens > 0 ? other.promptTokens : promptTokens,
      completionTokens: other.completionTokens > 0
          ? other.completionTokens
          : completionTokens,
      totalTokens: other.totalTokens > 0 ? other.totalTokens : totalTokens,
      cachedTokens: other.cachedTokens > 0 ? other.cachedTokens : cachedTokens,
      reasoningTokens: other.reasoningTokens > 0
          ? other.reasoningTokens
          : reasoningTokens,
    );
  }

  Map<String, Object?> toJson() => {
    'promptTokens': promptTokens,
    'completionTokens': completionTokens,
    'totalTokens': totalTokens,
    'cachedTokens': cachedTokens,
    'reasoningTokens': reasoningTokens,
  };

  factory AiUsage.fromJson(Map<String, Object?> json) => AiUsage(
    promptTokens: Json.asInt(json['promptTokens']) ?? 0,
    completionTokens: Json.asInt(json['completionTokens']) ?? 0,
    totalTokens: Json.asInt(json['totalTokens']) ?? 0,
    cachedTokens: Json.asInt(json['cachedTokens']) ?? 0,
    reasoningTokens: Json.asInt(json['reasoningTokens']) ?? 0,
  );
}

sealed class AiStreamEvent {
  const AiStreamEvent();
}

class AiTextDelta extends AiStreamEvent {
  const AiTextDelta(this.text);
  final String text;
}

class AiThinkingDelta extends AiStreamEvent {
  const AiThinkingDelta(this.text);
  final String text;
}

class AiToolCallDelta extends AiStreamEvent {
  const AiToolCallDelta({
    required this.index,
    this.id,
    this.name,
    this.argumentsDelta = '',
  });

  final int index;
  final String? id;
  final String? name;
  final String argumentsDelta;
}

class AiUsageEvent extends AiStreamEvent {
  const AiUsageEvent(this.usage);
  final AiUsage usage;
}

class AiDone extends AiStreamEvent {
  const AiDone({
    this.finishReason = AiFinishReason.stop,
    this.usage,
    this.contentBlocks = const [],
  });
  final AiFinishReason finishReason;
  final AiUsage? usage;

  /// Exact assistant content blocks as received: Anthropic content blocks or
  /// OpenAI Responses output items, kept so a pending tool turn can be replayed
  /// unchanged.
  final List<Map<String, Object?>> contentBlocks;
}

class AiError extends AiStreamEvent {
  const AiError({
    required this.message,
    this.code = 'provider_error',
    this.statusCode,
    this.retryable = false,
  });
  final String message;
  final String code;
  final int? statusCode;
  final bool retryable;
}

class AiResponse {
  const AiResponse({
    required this.text,
    this.thinking = '',
    this.toolCalls = const [],
    this.usage = const AiUsage(),
    this.finishReason = AiFinishReason.stop,
    this.contentBlocks = const [],
  });

  final String text;
  final String thinking;
  final List<ToolCall> toolCalls;
  final AiUsage usage;
  final AiFinishReason finishReason;
  final List<Map<String, Object?>> contentBlocks;
}
