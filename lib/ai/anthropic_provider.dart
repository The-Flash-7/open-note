// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../core/cancellation.dart';
import '../core/json.dart';
import '../core/network_logging.dart';
import '../domain/ai_provider.dart';
import 'anthropic_model_capabilities.dart';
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
    final modelCapabilities = AnthropicModelCapabilities.forModel(
      request.model,
    );
    final hasReplayableThinking = request.messages.any(
      (message) => message.providerContentBlocks.any(
        (block) =>
            block['type'] == 'thinking' || block['type'] == 'redacted_thinking',
      ),
    );
    final needsThinkingRecovery =
        modelCapabilities.supportsThinkingBlockRecovery &&
        hasReplayableThinking;

    final body = <String, Object?>{
      'model': request.model,
      'max_tokens': request.maxOutputTokens ?? config.maxOutputTokens,
      'messages': messages,
      'stream': true,
      if (modelCapabilities.acceptsSamplingParameters)
        'temperature': request.temperature.clamp(0.0, 1.0),
      if (system.isNotEmpty) 'system': system,
      if (needsThinkingRecovery)
        'thinking': {
          'type': 'adaptive',
          // Context compaction can change the prefix above a pending tool-use
          // turn. Let the API drop only the now-invalid block instead of
          // failing the continuation (beta header below).
          'block_binding': {'prefix_mismatch_behavior': 'drop_block'},
        },
      ...request.extraBody,
    };

    if (request.tools.isNotEmpty &&
        request.toolChoice.mode != AiToolChoiceMode.none) {
      body['tools'] = request.tools.map((t) => t.toAnthropicJson()).toList();
      var toolChoiceMode = request.toolChoice.mode;
      if ((toolChoiceMode == AiToolChoiceMode.required ||
              toolChoiceMode == AiToolChoiceMode.specific) &&
          !modelCapabilities.supportsForcedToolChoice) {
        // Newer models reject the request outright. Callers using
        // extractStructured add an explicit instruction; falling back to auto
        // also keeps other tool-loop callers working.
        toolChoiceMode = AiToolChoiceMode.auto;
      }
      body['tool_choice'] = switch (toolChoiceMode) {
        AiToolChoiceMode.auto => {'type': 'auto'},
        AiToolChoiceMode.none => {'type': 'none'},
        AiToolChoiceMode.required => {'type': 'any'},
        AiToolChoiceMode.specific => {
          'type': 'tool',
          'name': request.toolChoice.name,
        },
      };
    }

    final requestHeaders = <String, Object?>{};
    if (needsThinkingRecovery) {
      const beta = 'thinking-binding-controls-2026-08-01';
      var configuredBeta = '';
      for (final entry in config.headers.entries) {
        if (entry.key.toLowerCase() == 'anthropic-beta') {
          configuredBeta = entry.value;
          break;
        }
      }
      final betas = configuredBeta
          .split(',')
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)
          .toList();
      if (!betas.contains(beta)) betas.add(beta);
      requestHeaders['anthropic-beta'] = betas.join(',');
    }

    final dio = _client();
    Response<ResponseBody> response;
    try {
      response = await dio.post<ResponseBody>(
        config.chatCompletionsUrl,
        data: body,
        options: Options(
          responseType: ResponseType.stream,
          headers: requestHeaders.isEmpty ? null : requestHeaders,
        ),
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
    final contentBlocks = _AnthropicContentBlocks();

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
            contentBlocks.start(index, block);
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
            contentBlocks.delta(index, delta);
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
            yield AiDone(
              finishReason: finishReason,
              usage: usage,
              contentBlocks: contentBlocks.build(),
            );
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

      yield AiDone(
        finishReason: finishReason,
        usage: usage,
        contentBlocks: contentBlocks.build(),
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
                final fetchedMaxOutput = Json.asInt(map['max_tokens']);
                return AiModelInfo(
                  id: (map['id'] ?? '').toString(),
                  name: (map['display_name'] ?? map['id'] ?? '').toString(),
                  contextWindow:
                      Json.asInt(map['max_input_tokens']) ??
                      Json.asInt(map['context_window']) ??
                      ModelContextWindows.guess((map['id'] ?? '').toString()) ??
                      200000,
                  maxOutputTokens:
                      fetchedMaxOutput != null && fetchedMaxOutput > 0
                      ? fetchedMaxOutput
                      : 8192,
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
    'schema_enforcement_failed' => AiFinishReason.schemaFailed,
    'model_context_window_exceeded' => AiFinishReason.length,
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

/// Reconstructs the original assistant content blocks while streaming.
///
/// Later Anthropic models need signed thinking blocks (and their order)
/// replayed unchanged in a tool-use loop. The normal text/tool accumulators
/// are lossy by design, so keep the provider-native blocks alongside them.
class _AnthropicContentBlocks {
  final Map<int, _AnthropicContentBlockBuilder> _blocks = {};

  void start(int index, Map<String, dynamic> block) {
    _blocks[index] = _AnthropicContentBlockBuilder(block);
  }

  void delta(int index, Map<String, dynamic> delta) {
    _blocks[index]?.addDelta(delta);
  }

  List<Map<String, Object?>> build() {
    final indices = _blocks.keys.toList()..sort();
    return [for (final index in indices) _blocks[index]!.toJson()];
  }
}

class _AnthropicContentBlockBuilder {
  _AnthropicContentBlockBuilder(Map<String, dynamic> initial)
    : _type = (initial['type'] ?? '').toString(),
      _base = Map<String, Object?>.from(initial) {
    if (_type == 'text') {
      _text.write((initial['text'] ?? '').toString());
    } else if (_type == 'thinking') {
      _thinking.write((initial['thinking'] ?? '').toString());
      _signature.write((initial['signature'] ?? '').toString());
    }
  }

  final String _type;
  final Map<String, Object?> _base;
  final StringBuffer _text = StringBuffer();
  final StringBuffer _thinking = StringBuffer();
  final StringBuffer _signature = StringBuffer();
  final StringBuffer _partialJson = StringBuffer();

  void addDelta(Map<String, dynamic> delta) {
    switch ((delta['type'] ?? '').toString()) {
      case 'text_delta':
        _text.write((delta['text'] ?? '').toString());
        break;
      case 'thinking_delta':
        _thinking.write((delta['thinking'] ?? '').toString());
        break;
      case 'signature_delta':
        _signature.write((delta['signature'] ?? '').toString());
        break;
      case 'input_json_delta':
        _partialJson.write((delta['partial_json'] ?? '').toString());
        break;
    }
  }

  Map<String, Object?> toJson() {
    final block = Map<String, Object?>.from(_base);
    switch (_type) {
      case 'text':
        block['text'] = _text.toString();
        break;
      case 'thinking':
        block['thinking'] = _thinking.toString();
        if (_signature.isNotEmpty) block['signature'] = _signature.toString();
        break;
      case 'tool_use':
        final partial = _partialJson.toString().trim();
        if (partial.isNotEmpty) {
          try {
            block['input'] = Json.asMap(jsonDecode(partial));
          } catch (_) {
            // Keep the input from the block_start event. The tool-call
            // accumulator has its own defensive handling for invalid JSON.
          }
        }
        break;
    }
    return block;
  }
}
