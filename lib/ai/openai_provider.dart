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
import 'provider.dart';
import 'sse.dart';

/// Adapter for every OpenAI-compatible endpoint: OpenAI, DeepSeek, Moonshot,
/// Zhipu, Qwen, Baichuan, Ollama, LM Studio, vLLM, etc.
class OpenAiCompatibleProvider extends AiProvider {
  OpenAiCompatibleProvider(super.config);

  Dio _client() {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'text/event-stream',
      if (config.apiKey.isNotEmpty) 'Authorization': 'Bearer ${config.apiKey}',
      ...config.headers,
    };
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 30),
        sendTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(minutes: 10),
        headers: headers,
        validateStatus: (_) => true,
      ),
    )..interceptors.add(appNetworkLogger('ai-openai'));
  }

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
    final sendsTools =
        request.tools.isNotEmpty &&
        request.toolChoice.mode != AiToolChoiceMode.none;
    if (sendsTools &&
        capabilities.chatTools == OpenAiChatToolSupport.responsesOnly) {
      yield AiError(
        message:
            '模型 ${request.model} 无法通过 Chat Completions 调用工具；'
            '请改用 OpenAI Responses 协议。',
        code: 'responses_required',
      );
      return;
    }
    final tokenLimitField = capabilities.usesMaxCompletionTokens
        ? 'max_completion_tokens'
        : 'max_tokens';

    final body = <String, Object?>{
      'model': request.model,
      'messages': request.messages.map((m) => m.toOpenAiJson()).toList(),
      'stream': true,
      if (capabilities.acceptsSamplingParameters)
        'temperature': request.temperature,
      if (request.maxOutputTokens != null)
        tokenLimitField: request.maxOutputTokens,
      if (sendsTools &&
          capabilities.chatTools == OpenAiChatToolSupport.requiresNoReasoning)
        'reasoning_effort': 'none',
      if (config.supportsStreamUsage)
        'stream_options': const {'include_usage': true},
      ...request.extraBody,
    };

    if (sendsTools) {
      body['tools'] = request.tools.map((t) => t.toOpenAiJson()).toList();
      body['tool_choice'] = switch (request.toolChoice.mode) {
        AiToolChoiceMode.auto => 'auto',
        AiToolChoiceMode.none => 'none',
        AiToolChoiceMode.required => 'required',
        AiToolChoiceMode.specific => {
          'type': 'function',
          'function': {'name': request.toolChoice.name},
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
      yield const AiError(message: 'AI 服务返回了空响应', code: 'empty_response');
      return;
    }

    var finishReason = AiFinishReason.stop;
    var usage = const AiUsage();
    var doneEmitted = false;

    try {
      await for (final sse in SseParser.parse(stream)) {
        if (sse.data == '[DONE]') break;
        Map<String, dynamic> json;
        try {
          json = Json.asMap(jsonDecode(sse.data));
        } catch (_) {
          continue;
        }

        final error = json['error'];
        if (error != null) {
          final errorMap = Json.asMap(error);
          yield AiError(
            message: (errorMap['message'] ?? 'AI 服务返回错误').toString(),
            code: (errorMap['code'] ?? 'provider_error').toString(),
            statusCode: response.statusCode,
          );
          return;
        }

        final usageJson = Json.asMap(json['usage']);
        if (usageJson.isNotEmpty) {
          usage = _parseUsage(usageJson);
          yield AiUsageEvent(usage);
        }

        final choices = Json.asList(json['choices']);
        if (choices.isEmpty) continue;
        final choice = Json.asMap(choices.first);
        final delta = Json.asMap(choice['delta'] ?? choice['message']);

        final reasoning =
            delta['reasoning_content'] ??
            delta['reasoning'] ??
            delta['thinking'];
        if (reasoning is String && reasoning.isNotEmpty) {
          yield AiThinkingDelta(reasoning);
        }

        final content = delta['content'];
        if (content is String && content.isNotEmpty) {
          yield AiTextDelta(content);
        } else if (content is List) {
          final text = content
              .whereType<Map>()
              .map((part) => Json.asMap(part)['text'])
              .whereType<String>()
              .join();
          if (text.isNotEmpty) yield AiTextDelta(text);
        }

        final toolCalls = Json.asList(delta['tool_calls']);
        for (final raw in toolCalls) {
          final call = Json.asMap(raw);
          final function = Json.asMap(call['function']);
          yield AiToolCallDelta(
            index: Json.asInt(call['index']) ?? 0,
            id: call['id'] as String?,
            name: function['name'] as String?,
            argumentsDelta: (function['arguments'] ?? '').toString(),
          );
        }

        final finish = choice['finish_reason']?.toString();
        if (finish != null && finish.isNotEmpty) {
          finishReason = _mapFinishReason(finish);
        }
      }

      if (!doneEmitted) {
        doneEmitted = true;
        yield AiDone(finishReason: finishReason, usage: usage);
      }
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
          message: '解析流式响应失败：$error',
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
          if (config.apiKey.isNotEmpty)
            'Authorization': 'Bearer ${config.apiKey}',
          ...config.headers,
        },
        validateStatus: (_) => true,
      ),
    );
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
            // A gateway that only exposes the other URL shape answers 404;
            // try the next candidate before surfacing the error.
            if (status == 404) continue;
            throw lastError;
          }
          final payload = response.data is String
              ? Json.decodeMap(response.data as String)
              : Json.asMap(response.data);
          final models = Json.asList(payload['data'])
              .whereType<Map>()
              .map((raw) => AiModelInfo.fromJson(Json.asMap(raw)))
              .where((model) => model.id.isNotEmpty)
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

  AiUsage _parseUsage(Map<String, dynamic> json) {
    final promptDetails = Json.asMap(json['prompt_tokens_details']);
    final completionDetails = Json.asMap(json['completion_tokens_details']);
    return AiUsage(
      promptTokens: Json.asInt(json['prompt_tokens']) ?? 0,
      completionTokens: Json.asInt(json['completion_tokens']) ?? 0,
      totalTokens: Json.asInt(json['total_tokens']) ?? 0,
      // OpenAI and most compatible gateways report the hit under
      // prompt_tokens_details; DeepSeek reports it as a top-level field.
      cachedTokens:
          Json.asInt(promptDetails['cached_tokens']) ??
          Json.asInt(json['prompt_cache_hit_tokens']) ??
          0,
      reasoningTokens: Json.asInt(completionDetails['reasoning_tokens']) ?? 0,
    );
  }

  static AiFinishReason _mapFinishReason(String value) => switch (value) {
    'tool_calls' || 'function_call' => AiFinishReason.toolCalls,
    'length' => AiFinishReason.length,
    'content_filter' => AiFinishReason.contentFilter,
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
      401 || 403 => 'API Key 无效或没有权限（HTTP $status）$detail',
      404 => '接口地址或模型不存在（HTTP 404）$detail',
      429 => '请求过于频繁或额度不足（HTTP 429）$detail',
      400 => '请求参数被服务商拒绝（HTTP 400）$detail',
      _ => 'AI 服务返回 HTTP $status$detail',
    };
  }

  static String _networkMessage(DioException error) => switch (error.type) {
    DioExceptionType.connectionTimeout => '连接 AI 服务超时，请检查网络或接口地址',
    DioExceptionType.sendTimeout => '发送请求超时',
    DioExceptionType.receiveTimeout => 'AI 服务响应超时',
    DioExceptionType.connectionError => '无法连接 AI 服务，请检查网络、代理与接口地址',
    _ => 'AI 请求失败：${error.message ?? error.type.name}',
  };
}
