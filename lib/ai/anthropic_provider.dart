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
import 'provider.dart';
import 'sse.dart';

/// Native Anthropic Messages API adapter, including tool_use streaming.
class AnthropicProvider extends AiProvider {
  AnthropicProvider(super.config);

  Dio _client() => Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 30),
      sendTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(minutes: 10),
      headers: {
        'Content-Type': 'application/json',
        'Accept': 'text/event-stream',
        'x-api-key': config.apiKey,
        'anthropic-version': '2023-06-01',
        ...config.headers,
      },
      validateStatus: (_) => true,
    ),
  )..interceptors.add(appNetworkLogger('ai-anthropic'));

  @override
  Stream<AiStreamEvent> stream(
    AiRequest request, {
    CancellationToken? cancellationToken,
  }) async* {
    final cancelToken = CancelToken();
    cancellationToken?.onCancel((reason) {
      if (!cancelToken.isCancelled) cancelToken.cancel(reason);
    });

    final system = request.messages
        .where((m) => m.role == AiRole.system)
        .map((m) => m.content)
        .where((text) => text.trim().isNotEmpty)
        .join('\n\n');

    final messages = _convertMessages(
      request.messages.where((m) => m.role != AiRole.system).toList(),
    );

    final body = <String, Object?>{
      'model': request.model,
      'max_tokens': request.maxOutputTokens ?? config.maxOutputTokens,
      'messages': messages,
      'stream': true,
      'temperature': request.temperature.clamp(0.0, 1.0),
      if (system.isNotEmpty) 'system': system,
      ...request.extraBody,
    };

    if (request.tools.isNotEmpty &&
        request.toolChoice.mode != AiToolChoiceMode.none) {
      body['tools'] = request.tools.map((t) => t.toAnthropicJson()).toList();
      body['tool_choice'] = switch (request.toolChoice.mode) {
        AiToolChoiceMode.auto => {'type': 'auto'},
        AiToolChoiceMode.none => {'type': 'none'},
        AiToolChoiceMode.required => {'type': 'any'},
        AiToolChoiceMode.specific => {
          'type': 'tool',
          'name': request.toolChoice.name,
        },
      };
    }

    final dio = _client();
    Response<ResponseBody> response;
    try {
      response = await dio.post<ResponseBody>(
        config.chatCompletionsUrl,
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
      yield const AiError(message: 'Anthropic 返回了空响应', code: 'empty_response');
      return;
    }

    var finishReason = AiFinishReason.stop;
    var usage = const AiUsage();

    try {
      await for (final event in SseParser.parse(stream)) {
        Map<String, dynamic> json;
        try {
          json = Json.asMap(jsonDecode(event.data));
        } catch (_) {
          continue;
        }
        final type = (event.event ?? json['type'] ?? '').toString();

        switch (type) {
          case 'message_start':
            final message = Json.asMap(json['message']);
            final usageJson = Json.asMap(message['usage']);
            usage = AiUsage(
              promptTokens: Json.asInt(usageJson['input_tokens']) ?? 0,
              cachedTokens:
                  Json.asInt(usageJson['cache_read_input_tokens']) ?? 0,
            );
            yield AiUsageEvent(usage);
            break;

          case 'content_block_start':
            final index = Json.asInt(json['index']) ?? 0;
            final block = Json.asMap(json['content_block']);
            if (block['type'] == 'tool_use') {
              yield AiToolCallDelta(
                index: index,
                id: block['id'] as String?,
                name: block['name'] as String?,
                argumentsDelta: '',
              );
            }
            break;

          case 'content_block_delta':
            final index = Json.asInt(json['index']) ?? 0;
            final delta = Json.asMap(json['delta']);
            switch (delta['type']) {
              case 'text_delta':
                final text = delta['text'];
                if (text is String && text.isNotEmpty) yield AiTextDelta(text);
                break;
              case 'thinking_delta':
                final thinking = delta['thinking'];
                if (thinking is String && thinking.isNotEmpty) {
                  yield AiThinkingDelta(thinking);
                }
                break;
              case 'input_json_delta':
                final partial = delta['partial_json'];
                if (partial is String && partial.isNotEmpty) {
                  yield AiToolCallDelta(index: index, argumentsDelta: partial);
                }
                break;
              case 'signature_delta':
                break;
            }
            break;

          case 'message_delta':
            final delta = Json.asMap(json['delta']);
            final stop = delta['stop_reason']?.toString();
            if (stop != null) finishReason = _mapFinishReason(stop);
            final usageJson = Json.asMap(json['usage']);
            final output = Json.asInt(usageJson['output_tokens']) ?? 0;
            if (output > 0) {
              usage = usage.merge(
                AiUsage(
                  promptTokens: usage.promptTokens,
                  completionTokens: output,
                  totalTokens: usage.promptTokens + output,
                ),
              );
              yield AiUsageEvent(usage);
            }
            break;

          case 'message_stop':
            yield AiDone(finishReason: finishReason, usage: usage);
            return;

          case 'error':
            final error = Json.asMap(json['error']);
            yield AiError(
              message: (error['message'] ?? 'Anthropic 返回错误').toString(),
              code: (error['type'] ?? 'provider_error').toString(),
            );
            return;

          default:
            break;
        }
      }

      yield AiDone(finishReason: finishReason, usage: usage);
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
          message: '解析 Anthropic 流式响应失败：$error',
          code: 'stream_parse_error',
          retryable: true,
        );
      }
    } finally {
      dio.close(force: true);
    }
  }

  @override
  Future<List<AiModelInfo>> fetchModels() async {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 20),
        headers: {
          'x-api-key': config.apiKey,
          'anthropic-version': '2023-06-01',
          ...config.headers,
        },
        validateStatus: (_) => true,
      ),
    )..interceptors.add(appNetworkLogger('ai-anthropic-models'));
    AiProviderException? lastError;
    try {
      for (final url in config.modelsUrls) {
        try {
          final response = await dio.get<Object?>(url);
          final status = response.statusCode ?? 500;
          if (status >= 400) {
            lastError = AiProviderException(
              _httpMessage(status, _bodyText(response.data)),
              statusCode: status,
            );
            if (status == 404) continue;
            throw lastError;
          }
          final payload = response.data is String
              ? Json.decodeMap(response.data as String)
              : Json.asMap(response.data);
          final models = Json.asList(payload['data'])
              .whereType<Map>()
              .map((raw) {
                final map = Json.asMap(raw);
                return AiModelInfo(
                  id: (map['id'] ?? '').toString(),
                  name: (map['display_name'] ?? map['id'] ?? '').toString(),
                  contextWindow:
                      Json.asInt(map['context_window']) ??
                      ModelContextWindows.guess((map['id'] ?? '').toString()) ??
                      200000,
                  supportsTools: true,
                  supportsVision: true,
                );
              })
              .where((m) => m.id.isNotEmpty)
              .toList();
          if (models.isEmpty) {
            throw AiProviderException('服务商返回了空的模型列表（$url）', statusCode: status);
          }
          return models;
        } on DioException catch (error) {
          if (error.response?.statusCode == 404) {
            lastError = AiProviderException(
              _httpMessage(404, _bodyText(error.response?.data)),
              statusCode: 404,
            );
            continue;
          }
          throw AiProviderException(_networkMessage(error));
        }
      }
      throw lastError ?? AiProviderException('无法获取模型列表，请检查接口地址');
    } finally {
      dio.close(force: true);
    }
  }

  static String _bodyText(Object? data) {
    if (data == null) return '';
    if (data is String) return data;
    return Json.encode(data);
  }

  List<Map<String, Object?>> _convertMessages(List<AiMessage> messages) {
    final converted = <Map<String, Object?>>[];
    for (final message in messages) {
      final json = message.toAnthropicJson();
      final role = (json['role'] ?? 'user').toString();
      if (converted.isNotEmpty && converted.last['role'] == role) {
        final previous = converted.removeLast();
        final merged = _mergeContent(previous['content'], json['content']);
        converted.add({'role': role, 'content': merged});
      } else {
        converted.add({'role': role, 'content': json['content']});
      }
    }
    if (converted.isEmpty || converted.first['role'] != 'user') {
      converted.insert(0, {
        'role': 'user',
        'content': [
          {'type': 'text', 'text': '(continuing)'},
        ],
      });
    }
    return converted;
  }

  Object? _mergeContent(Object? a, Object? b) {
    if (a is List && b is List) return [...a, ...b];
    if (a is String && b is String) {
      return [
        {'type': 'text', 'text': a},
        {'type': 'text', 'text': b},
      ];
    }
    if (a is String && b is List) {
      return [
        {'type': 'text', 'text': a},
        ...b,
      ];
    }
    if (a is List && b is String) {
      return [
        ...a,
        {'type': 'text', 'text': b},
      ];
    }
    return b;
  }

  static AiFinishReason _mapFinishReason(String value) => switch (value) {
    'tool_use' => AiFinishReason.toolCalls,
    'max_tokens' => AiFinishReason.length,
    'refusal' => AiFinishReason.contentFilter,
    _ => AiFinishReason.stop,
  };

  static Future<String> _readBody(ResponseBody? body) async {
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

  static String _errorDetail(String body) {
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

  static String _httpMessage(int? status, String body) {
    final detail = body.trim().isEmpty ? '' : '：${_errorDetail(body)}';
    return switch (status) {
      401 || 403 => 'Anthropic API Key 无效或没有权限（HTTP $status）$detail',
      404 => '接口地址或模型不存在（HTTP 404）$detail',
      429 => '请求过于频繁或额度不足（HTTP 429）$detail',
      400 => '请求参数被 Anthropic 拒绝（HTTP 400）$detail',
      _ => 'Anthropic 返回 HTTP $status$detail',
    };
  }

  static String _networkMessage(DioException error) => switch (error.type) {
    DioExceptionType.connectionTimeout => '连接 Anthropic 超时',
    DioExceptionType.sendTimeout => '发送请求超时',
    DioExceptionType.receiveTimeout => 'Anthropic 响应超时',
    DioExceptionType.connectionError => '无法连接 Anthropic，请检查网络与代理',
    _ => 'Anthropic 请求失败：${error.message ?? error.type.name}',
  };
}
