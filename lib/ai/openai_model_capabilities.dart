// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

/// How a GPT family can call application tools through Chat Completions.
enum OpenAiChatToolSupport {
  /// Function tools work with the request's usual reasoning settings.
  supported,

  /// Function tools work only when `reasoning_effort` is `none`.
  requiresNoReasoning,

  /// The model accepts Chat Completions only without tools. Function tools
  /// must use the Responses API instead.
  responsesOnly,
}

/// Request-shape differences between OpenAI model families.
///
/// OpenAI's reasoning models have changed the Chat Completions contract several
/// times: the token-limit field changed from `max_tokens` to
/// `max_completion_tokens`, sampling parameters stopped being accepted while
/// reasoning, and recent GPT-6 models only take function tools through the
/// Responses API. Those are API rules, not model preferences, so keep them in
/// one place instead of spreading model-name checks through the adapters.
class OpenAiModelCapabilities {
  const OpenAiModelCapabilities({
    required this.acceptsSamplingParameters,
    required this.usesMaxCompletionTokens,
    required this.chatTools,
    required this.supportsReasoningSummary,
  });

  /// Whether `temperature` can be sent for this model.
  ///
  /// GPT-5.4 and later accept a custom temperature only with reasoning
  /// disabled. We never send `reasoning_effort: none` just to make a sampling
  /// parameter work, so the safe request shape omits it for these families.
  final bool acceptsSamplingParameters;

  /// Whether Chat Completions requires `max_completion_tokens` instead of the
  /// deprecated `max_tokens`.
  final bool usesMaxCompletionTokens;

  /// How function tools are supported by Chat Completions.
  final OpenAiChatToolSupport chatTools;

  /// Whether the Responses API accepts `reasoning.summary`.
  final bool supportsReasoningSummary;

  /// Non-reasoning OpenAI and third-party OpenAI-compatible models.
  static const OpenAiModelCapabilities legacy = OpenAiModelCapabilities(
    acceptsSamplingParameters: true,
    usesMaxCompletionTokens: false,
    chatTools: OpenAiChatToolSupport.supported,
    supportsReasoningSummary: false,
  );

  /// Per-model fallback for an endpoint that is not recognisably a GPT model.
  ///
  /// A custom gateway may still speak the historical OpenAI request shape, so
  /// keep the old, permissive behaviour for it.
  static const OpenAiModelCapabilities permissive = OpenAiModelCapabilities(
    acceptsSamplingParameters: true,
    usesMaxCompletionTokens: false,
    chatTools: OpenAiChatToolSupport.supported,
    supportsReasoningSummary: false,
  );

  /// GPT-5.1 through GPT-5.3 and the older o-series.
  static const OpenAiModelCapabilities reasoningChatTools =
      OpenAiModelCapabilities(
        acceptsSamplingParameters: false,
        usesMaxCompletionTokens: true,
        chatTools: OpenAiChatToolSupport.supported,
        supportsReasoningSummary: true,
      );

  /// GPT-5.4 through GPT-5.6 and GPT-6 Sol/Luna only allow Chat Completions
  /// function tools when reasoning is explicitly disabled.
  static const OpenAiModelCapabilities chatToolsNeedNoReasoning =
      OpenAiModelCapabilities(
        acceptsSamplingParameters: false,
        usesMaxCompletionTokens: true,
        chatTools: OpenAiChatToolSupport.requiresNoReasoning,
        supportsReasoningSummary: true,
      );

  /// GPT-6.1 (Sol/Terra), GPT-6.2, GPT-6.3, and GPT-6 Astra. OpenAI's model
  /// pages direct function calling to the Responses API for these models; the
  /// Chat Completions endpoint is text-only there.
  static const OpenAiModelCapabilities responsesForTools =
      OpenAiModelCapabilities(
        acceptsSamplingParameters: false,
        usesMaxCompletionTokens: true,
        chatTools: OpenAiChatToolSupport.responsesOnly,
        supportsReasoningSummary: true,
      );

  /// An unknown future GPT should be handled the same way as the newest
  /// generation: omitting rejected parameters and routing tools through
  /// Responses is safer than sending a request that returns HTTP 400.
  static const OpenAiModelCapabilities futureGpt = OpenAiModelCapabilities(
    acceptsSamplingParameters: false,
    usesMaxCompletionTokens: true,
    chatTools: OpenAiChatToolSupport.responsesOnly,
    supportsReasoningSummary: true,
  );

  /// Resolve by model family so dated snapshots and future point releases keep
  /// the same request rules.
  static OpenAiModelCapabilities forModel(String modelId) {
    var id = modelId.trim().toLowerCase();
    if (id.startsWith('openai/')) id = id.substring('openai/'.length);
    // `gpt-6.2-sol-2026-09-01` -> `gpt-6.2-sol`.
    id = id.replaceFirst(RegExp(r'-\d{4}-\d{2}-\d{2}$'), '');
    id = id.replaceFirst(RegExp(r'-\d{8}$'), '');

    switch (id) {
      case 'gpt-6.3-astra':
      case 'gpt-6.2-astra':
      case 'gpt-6.2-sol':
      case 'gpt-6.1-sol':
      case 'gpt-6.1-terra':
      case 'gpt-6-astra':
        return responsesForTools;

      case 'gpt-6-sol':
      case 'gpt-6-luna':
        return chatToolsNeedNoReasoning;

      case 'gpt-5.6':
      case 'gpt-5.6-sol':
      case 'gpt-5.6-terra':
      case 'gpt-5.6-luna':
      case 'gpt-5.5':
      case 'gpt-5.4':
        return chatToolsNeedNoReasoning;
    }

    // GPT-5.1, GPT-5.2, GPT-5.3, and the older GPT-5 / o-series reasoning
    // models accept chat function tools with reasoning; only their sampling
    // parameters and token-limit field changed.
    if (RegExp(r'^gpt-5(?:\.|\b)').hasMatch(id) ||
        RegExp(r'^o[1-9](?:\.|\b)').hasMatch(id)) {
      return reasoningChatTools;
    }
    if (id.startsWith('gpt-4') ||
        id.startsWith('gpt-3.5') ||
        id.startsWith('chatgpt-')) {
      return legacy;
    }
    if (id.startsWith('gpt-')) return futureGpt;
    return permissive;
  }
}
