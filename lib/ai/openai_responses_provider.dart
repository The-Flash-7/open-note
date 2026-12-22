// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../core/cancellation.dart';
import '../core/json.dart';
import '../core/network_logging.dart';
import '../domain/ai_provider.dart';
import 'models.dart';
import 'openai_model_capabilities.dart';
import 'openai_provider.dart';
import 'provider.dart';
import 'sse.dart';

/// Native OpenAI Responses API adapter.
///
/// Newer GPT models (GPT-6.1 and later) only allow function tools through
/// `/v1/responses`; Chat Completions remains text-only for them. This adapter
/// also round-trips the opaque reasoning items returned by Responses so a tool
/// call can continue with the same reasoning context. Requests are stateless
/// (`store: false`) and encrypted reasoning content is explicitly included.
class OpenAiResponsesProvider extends AiProvider {
  OpenAiResponsesProvider(super.config);

  Dio _client() => Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 30),
      sendTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(minutes: 10),
      headers: {
        'Content-Type': 'application/json',
        'Accept': 'text/event-stream',
        if (config.apiKey.isNotEmpty)
          'Authorization': 'Bearer ${config.apiKey}',
        ...config.headers,
      },
      validateStatus: (_) => true,
    ),
  )..interceptors.add(appNetworkLogger('ai-openai-responses'));

  @override
  Stream<AiStreamEvent> stream(
    AiRequest request, {
    CancellationToken? cancellationToken,
  }) async* {
    final cancelToken = CancelToken();
    cancellationToken?.onCancel((reason) {
      if (!cancelToken.isCancelled) cancelToken.cancel(reason);
    });

    final capabilities = OpenAiModelCapabilities.forModel(request.model);
    final body = _requestBody(request, capabilities);
    final dio = _client();
    Response<ResponseBody> response;
    try {
      response = await dio.post<ResponseBody>(
        config.responsesUrl,
        data: body,
        options: Options(responseType: ResponseType.stream),
        cancelToken: cancelToken,
      );
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) {
        yield const AiDone(finishReason: AiFinishReason.cancelled);
        return;
      }
      yield AiError(
        message: _networkMessage(error),
        code: 'network_error',
        retryable: true,
      );
      return;
    }

    if (response.statusCode == null || response.statusCode! >= 400) {
      final text = await _readBody(response.data);
      yield AiError(
        message: _httpMessage(response.statusCode, text),
        code: 'http_${response.statusCode}',
        statusCode: response.statusCode,
        retryable: (response.statusCode ?? 500) >= 500,
      );
      return;
    }

    final stream = response.data?.stream;
    if (stream == null) {
      yield const AiError(message: 'OpenAI 返回了空响应', code: 'empty_response');
      return;
    }

    final outputItems = <int, Map<String, Object?>>{};
    final argumentStreams = <int, StringBuffer>{};
    var textEmitted = false;
    var finishReason = AiFinishReason.stop;
    var usage = const AiUsage();

    try {
      await for (final sse in SseParser.parse(stream)) {
        Map<String, dynamic> json;
        try {
          json = Json.asMap(jsonDecode(sse.data));
        } catch (_) {
          continue;
        }
        final type = (sse.event ?? json['type'] ?? '').toString();

        switch (type) {
          case 'response.output_item.added':
            final index = Json.asInt(json['output_index']) ?? 0;
            final item = Json.asMap(json['item']);
            if (item['type'] == 'function_call') {
              final initial = item['arguments']?.toString() ?? '';
              if (initial.isNotEmpty) {
                argumentStreams
                    .putIfAbsent(index, StringBuffer.new)
                    .write(initial);
              }
              yield AiToolCallDelta(
                index: index,
                id: (item['call_id'] ?? item['id'])?.toString(),
                name: item['name']?.toString(),
                argumentsDelta: initial,
              );
            }
            break;

          case 'response.output_text.delta':
            final delta = json['delta'];
            if (delta is String && delta.isNotEmpty) {
              textEmitted = true;
              yield AiTextDelta(delta);
            }
            break;

          case 'response.reasoning_summary_text.delta':
          case 'response.reasoning_text.delta':
            final delta = json['delta'];
            if (delta is String && delta.isNotEmpty) {
              yield AiThinkingDelta(delta);
            }
            break;

          case 'response.refusal.delta':
            final delta = json['delta'];
            if (delta is String && delta.isNotEmpty) {
              textEmitted = true;
              yield AiTextDelta(delta);
            }
            break;

          case 'response.function_call_arguments.delta':
            final index = Json.asInt(json['output_index']) ?? 0;
            final delta = json['delta']?.toString() ?? '';
            if (delta.isNotEmpty) {
              argumentStreams.putIfAbsent(index, StringBuffer.new).write(delta);
              yield AiToolCallDelta(index: index, argumentsDelta: delta);
            }
            break;

          case 'response.output_item.done':
            final index = Json.asInt(json['output_index']) ?? 0;
            final item = Map<String, Object?>.from(Json.asMap(json['item']));
            outputItems[index] = item;
            if (item['type'] == 'function_call') {
              final finalArguments = item['arguments']?.toString() ?? '';
              final streamed = argumentStreams[index]?.toString() ?? '';
              if (streamed.isEmpty && finalArguments.isNotEmpty) {
                argumentStreams[index] = StringBuffer(finalArguments);
                yield AiToolCallDelta(
                  index: index,
                  id: (item['call_id'] ?? item['id'])?.toString(),
                  name: item['name']?.toString(),
                  argumentsDelta: finalArguments,
                );
              }
            }
            break;

          case 'response.completed':
            final payload = Json.asMap(json['response']);
            usage = _responsesUsage(payload['usage']) ?? usage;
            final output = _responsesOutput(payload, outputItems);
            if (!textEmitted) {
              final text = _responsesText(output);
              if (text.isNotEmpty) {
                textEmitted = true;
                yield AiTextDelta(text);
              }
            }
            finishReason = output.any((item) => item['type'] == 'function_call')
                ? AiFinishReason.toolCalls
                : AiFinishReason.stop;
            yield AiUsageEvent(usage);
            yield AiDone(
              finishReason: finishReason,
              usage: usage,
              contentBlocks: output,
            );
            return;

          case 'response.incomplete':
            final payload = Json.asMap(json['response']);
            usage = _responsesUsage(payload['usage']) ?? usage;
            final output = _responsesOutput(payload, outputItems);
            if (!textEmitted) {
              final text = _responsesText(output);
              if (text.isNotEmpty) {
                textEmitted = true;
                yield AiTextDelta(text);
              }
            }
            finishReason = _incompleteFinishReason(payload);
            yield AiUsageEvent(usage);
            yield AiDone(
              finishReason: finishReason,
              usage: usage,
              contentBlocks: output,
            );
            return;

          case 'response.failed':
            final payload = Json.asMap(json['response']);
            final error = Json.asMap(payload['error']);
            yield AiError(
              message: (error['message'] ?? 'OpenAI Responses API 返回了失败响应')
                  .toString(),
              code: (error['code'] ?? 'provider_error').toString(),
            );
            return;

          case 'error':
            yield AiError(
              message: (json['message'] ?? 'OpenAI Responses API 返回错误')
                  .toString(),
              code: (json['code'] ?? 'provider_error').toString(),
            );
            return;
        }
      }

      // A clean SSE stream normally ends with response.completed. Be tolerant
      // of a missing terminal event, but still inspect completed items in case
      // the final bookkeeping event was lost.
      final output = _sortedOutput(outputItems);
      if (!textEmitted) {
        final text = _responsesText(output);
        if (text.isNotEmpty) yield AiTextDelta(text);
      }
      finishReason = output.any((item) => item['type'] == 'function_call')
          ? AiFinishReason.toolCalls
          : AiFinishReason.stop;
      yield AiDone(
        finishReason: finishReason,
        usage: usage,
        contentBlocks: output,
      );
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) {
        yield const AiDone(finishReason: AiFinishReason.cancelled);
        return;
      }
      yield AiError(
        message: _networkMessage(error),
        code: 'stream_error',
        retryable: true,
      );
    } catch (error) {
      if (cancelToken.isCancelled) {
        yield const AiDone(finishReason: AiFinishReason.cancelled);
      } else {
        yield AiError(
          message: '解析 OpenAI Responses 流式响应失败：$error',
          code: 'stream_parse_error',
          retryable: true,
        );
      }
    } finally {
      dio.close(force: true);
    }
  }

  Map<String, Object?> _requestBody(
    AiRequest request,
    OpenAiModelCapabilities capabilities,
  ) {
    final instructions = request.messages
        .where((message) => message.role == AiRole.system)
        .map((message) => message.content)
        .where((text) => text.trim().isNotEmpty)
        .join('\n\n');
    final input = <Map<String, Object?>>[];
    for (final message in request.messages) {
      switch (message.role) {
        case AiRole.system:
          break;
        case AiRole.user:
          input.add({'role': 'user', 'content': message.content});
        case AiRole.assistant:
          if (message.providerContentBlocks.isNotEmpty) {
            input.addAll(message.providerContentBlocks);
            break;
          }
          if (message.content.isNotEmpty) {
            input.add({'role': 'assistant', 'content': message.content});
          }
          for (final call in message.toolCalls) {
            input.add({
              'type': 'function_call',
              'call_id': call.id,
              'name': call.name,
              'arguments': call.argumentsJson,
            });
          }
        case AiRole.tool:
          input.add({
            'type': 'function_call_output',
            'call_id': message.toolCallId ?? '',
            'output': message.content,
          });
      }
    }

    final body = <String, Object?>{
      'model': request.model,
      'input': input,
      'stream': true,
      'store': false,
      if (instructions.isNotEmpty) 'instructions': instructions,
      if (request.maxOutputTokens != null)
        'max_output_tokens': request.maxOutputTokens,
      if (capabilities.acceptsSamplingParameters)
        'temperature': request.temperature,
      if (capabilities.supportsReasoningSummary) ...{
        'include': const ['reasoning.encrypted_content'],
        'reasoning': const {'summary': 'auto'},
      },
    };

    if (request.tools.isNotEmpty &&
        request.toolChoice.mode != AiToolChoiceMode.none) {
      body['tools'] = [
        for (final tool in request.tools)
          {
            'type': 'function',
            'name': tool.name,
            'description': tool.description,
            'parameters': tool.inputSchema,
            'strict': false,
          },
      ];
      body['tool_choice'] = switch (request.toolChoice.mode) {
        AiToolChoiceMode.auto => 'auto',
        AiToolChoiceMode.none => 'none',
        AiToolChoiceMode.required => 'required',
        AiToolChoiceMode.specific => {
          'type': 'function',
          'name': request.toolChoice.name,
        },
      };
    }

    body.addAll(request.extraBody);
    return body;
  }

  static AiUsage? _responsesUsage(Object? raw) {
    if (raw is! Map) return null;
    final json = Json.asMap(raw);
    final input = Json.asInt(json['input_tokens']) ?? 0;
    final output = Json.asInt(json['output_tokens']) ?? 0;
    final inputDetails = Json.asMap(json['input_tokens_details']);
    final outputDetails = Json.asMap(json['output_tokens_details']);
    return AiUsage(
      promptTokens: input,
      completionTokens: output,
      totalTokens: Json.asInt(json['total_tokens']) ?? input + output,
      cachedTokens: Json.asInt(inputDetails['cached_tokens']) ?? 0,
      reasoningTokens: Json.asInt(outputDetails['reasoning_tokens']) ?? 0,
    );
  }

  static List<Map<String, Object?>> _responsesOutput(
    Map<String, dynamic> response,
    Map<int, Map<String, Object?>> fallback,
  ) {
    final output = Json.asList(response['output'])
        .whereType<Map>()
        .map((item) => Map<String, Object?>.from(Json.asMap(item)))
        .toList();
    return output.isNotEmpty ? output : _sortedOutput(fallback);
  }

  static List<Map<String, Object?>> _sortedOutput(
    Map<int, Map<String, Object?>> items,
  ) {
    final indices = items.keys.toList()..sort();
    return [for (final index in indices) items[index]!];
  }

  static String _responsesText(List<Map<String, Object?>> output) {
    final text = StringBuffer();
    for (final item in output) {
      if (item['type'] != 'message') continue;
      for (final part in Json.asList(item['content']).whereType<Map>()) {
        final content = Json.asMap(part);
        if (content['type'] == 'output_text' && content['text'] is String) {
          text.write(content['text']);
        } else if (content['type'] == 'refusal' &&
            content['refusal'] is String) {
          text.write(content['refusal']);
        }
      }
    }
    return text.toString();
  }

  static AiFinishReason _incompleteFinishReason(Map<String, dynamic> response) {
    final details = Json.asMap(response['incomplete_details']);
    return switch (details['reason']) {
      'max_output_tokens' || 'max_messages' => AiFinishReason.length,
      'content_filter' => AiFinishReason.contentFilter,
      _ => AiFinishReason.stop,
    };
  }

  @override
  Future<List<AiModelInfo>> fetchModels() =>
      OpenAiCompatibleProvider(config).fetchModels();
}

Future<String> _readBody(ResponseBody? body) async {
  if (body == null) return '';
  try {
    final bytes = <int>[];
    await for (final chunk in body.stream) {
      bytes.addAll(chunk);
      if (bytes.length > 64 * 1024) break;
    }
    return utf8.decode(bytes, allowMalformed: true);
  } catch (_) {
    return '';
  }
}

String _errorDetail(String body) {
  final text = body.trim();
  if (text.isEmpty) return '';
  final error = Json.asMap(Json.decodeMap(text)['error']);
  final message =
      Json.asString(error['message']) ?? Json.asString(error['type']);
  final detail = (message == null || message.trim().isEmpty)
      ? text
      : message.trim();
  return detail.length > 300 ? '${detail.substring(0, 300)}…' : detail;
}

String _httpMessage(int? status, String body) {
  final detail = body.trim().isEmpty ? '' : '：${_errorDetail(body)}';
  return switch (status) {
    401 || 403 => 'API Key 无效或没有权限（HTTP $status）$detail',
    404 => '接口地址或模型不存在（HTTP 404）$detail',
    429 => '请求过于频繁或额度不足（HTTP 429）$detail',
    400 => '请求参数被服务商拒绝（HTTP 400）$detail',
    _ => 'AI 服务返回 HTTP $status$detail',
  };
}

String _networkMessage(DioException error) => switch (error.type) {
  DioExceptionType.connectionTimeout => '连接 AI 服务超时，请检查网络或接口地址',
  DioExceptionType.sendTimeout => '发送请求超时',
  DioExceptionType.receiveTimeout => 'AI 服务响应超时',
  DioExceptionType.connectionError => '无法连接 AI 服务，请检查网络、代理与接口地址',
  _ => 'AI 请求失败：${error.message ?? error.type.name}',
};
