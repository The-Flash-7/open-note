// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

/// Request-shape differences between Claude model generations.
///
/// These are API rules, not tuning preferences. For example, newer Claude
/// models return HTTP 400 when a request still sends a non-default temperature,
/// and some generations no longer accept a forced [tool_choice]. Keeping the
/// rules in one place stops individual callers from guessing from a model name.
class AnthropicModelCapabilities {
  const AnthropicModelCapabilities({
    required this.acceptsSamplingParameters,
    required this.supportsForcedToolChoice,
    required this.usesStructuredOutputsV2,
    required this.supportsThinkingBlockRecovery,
  });

  /// Whether `temperature` (and the other sampling parameters) can be sent.
  ///
  /// Claude 4.7 and newer reject non-default values with HTTP 400. Sending the
  /// parameters to an older model is still valid.
  final bool acceptsSamplingParameters;

  /// Whether `tool_choice: {"type": "tool"}` / `{"type": "any"}` is accepted.
  ///
  /// The Sonnet/Opus 5.5 and 5.6 generations and the Fable/Mythos family
  /// reject forced calls. Haiku 5.5 is the exception: it still accepts them
  /// (and a forced call skips thinking before the tool call).
  final bool supportsForcedToolChoice;

  /// Structured Outputs v2: a strict JSON/tool response can finish without
  /// matching the schema and reports `schema_enforcement_failed`.
  final bool usesStructuredOutputsV2;

  /// Whether the `thinking-binding-controls-2026-08-01` beta can make a
  /// thinking block whose prefix changed recover with `drop_block`.
  ///
  /// Only needed when a history rewrite (for example context compaction)
  /// invalidates a block that a tool-use turn must replay.
  final bool supportsThinkingBlockRecovery;

  static const AnthropicModelCapabilities legacy = AnthropicModelCapabilities(
    acceptsSamplingParameters: true,
    supportsForcedToolChoice: true,
    usesStructuredOutputsV2: false,
    supportsThinkingBlockRecovery: false,
  );

  /// Claude 4.7 through Sonnet 5 (and Haiku 5.5): no sampling parameters, but
  /// forced tool choice is still accepted.
  static const AnthropicModelCapabilities adaptive = AnthropicModelCapabilities(
    acceptsSamplingParameters: false,
    supportsForcedToolChoice: true,
    usesStructuredOutputsV2: false,
    supportsThinkingBlockRecovery: false,
  );

  static const AnthropicModelCapabilities adaptiveWithBinding =
      AnthropicModelCapabilities(
        acceptsSamplingParameters: false,
        supportsForcedToolChoice: true,
        usesStructuredOutputsV2: false,
        supportsThinkingBlockRecovery: true,
      );

  /// Sonnet/Opus 5.5 and Fable/Mythos 5.1: no sampling and no forced calls.
  static const AnthropicModelCapabilities adaptiveWithoutForcedTools =
      AnthropicModelCapabilities(
        acceptsSamplingParameters: false,
        supportsForcedToolChoice: false,
        usesStructuredOutputsV2: false,
        supportsThinkingBlockRecovery: true,
      );

  static const AnthropicModelCapabilities structuredV2 =
      AnthropicModelCapabilities(
        acceptsSamplingParameters: false,
        supportsForcedToolChoice: false,
        usesStructuredOutputsV2: true,
        supportsThinkingBlockRecovery: true,
      );

  /// A future Claude model should be handled conservatively: omitting a
  /// sampling parameter or avoiding a forced call is safe, while sending one
  /// the model rejects fails the whole request.
  static const AnthropicModelCapabilities futureClaude =
      AnthropicModelCapabilities(
        acceptsSamplingParameters: false,
        supportsForcedToolChoice: false,
        usesStructuredOutputsV2: true,
        supportsThinkingBlockRecovery: true,
      );

  /// Non-Claude models behind an Anthropic-compatible gateway keep the
  /// historical request shape. Anthropic's Claude-specific rules do not apply.
  static const AnthropicModelCapabilities permissive =
      AnthropicModelCapabilities(
        acceptsSamplingParameters: true,
        supportsForcedToolChoice: true,
        usesStructuredOutputsV2: false,
        supportsThinkingBlockRecovery: false,
      );

  /// Resolve by Claude model family instead of by a single literal ID so dated
  /// snapshots and future point releases keep the same rules.
  static AnthropicModelCapabilities forModel(String modelId) {
    var id = modelId.trim().toLowerCase();
    if (id.startsWith('anthropic/')) id = id.substring('anthropic/'.length);
    // `claude-haiku-4-5-20251001` -> `claude-haiku-4-5`.
    id = id.replaceFirst(RegExp(r'-\d{8}$'), '');

    // Claude 4.7 and later no longer accept sampling parameters (the API
    // parameter table calls out 4.7+ explicitly). Pick off the exceptions
    // before the broader adaptive family fallback.
    switch (id) {
      case 'claude-haiku-4-5':
      case 'claude-opus-4-6':
      case 'claude-sonnet-4-6':
        return legacy;

      case 'claude-opus-4-7':
      case 'claude-opus-4-8':
      case 'claude-opus-5':
      case 'claude-sonnet-5':
        return adaptive;

      case 'claude-haiku-5-5':
        return adaptiveWithBinding;

      case 'claude-opus-5-5':
      case 'claude-sonnet-5-5':
      case 'claude-fable-5-1':
      case 'claude-fable-5-2':
      case 'claude-mythos-5-1':
      case 'claude-mythos-5-2':
        return adaptiveWithoutForcedTools;

      case 'claude-opus-5-6':
      case 'claude-sonnet-5-6':
        return structuredV2;
    }

    // Fable 5 / Mythos 5 predate the forced-call removal but already reject
    // sampling parameters; later point releases follow Fable 5.1's rules.
    if (id == 'claude-fable-5' || id == 'claude-mythos-5') return adaptive;
    if (id.startsWith('claude-fable-') || id.startsWith('claude-mythos-')) {
      return futureClaude;
    }
    if (id.startsWith('claude-')) return futureClaude;
    return permissive;
  }
}
