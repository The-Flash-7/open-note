// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import '../core/json.dart';

enum AiProtocol { openaiCompatible, openAiResponses, anthropic, ollama }

class AiModelInfo {
  const AiModelInfo({
    required this.id,
    this.name,
    this.contextWindow,
    this.maxOutputTokens = 8192,
    this.supportsTools = true,
    this.supportsVision = false,
    this.supportsReasoning = false,
    this.inputPricePerMillion,
    this.outputPricePerMillion,
  });

  final String id;
  final String? name;

  /// The window the provider published, when it publishes one. `/models`
  /// endpoints usually do not, so this is null more often than not; the
  /// settings default the number the user sees.
  final int? contextWindow;
  final int maxOutputTokens;
  final bool supportsTools;
  final bool supportsVision;
  final bool supportsReasoning;
  final double? inputPricePerMillion;
  final double? outputPricePerMillion;

  String get label => name ?? id;

  Map<String, Object?> toJson() => {
    'id': id,
    if (name != null) 'name': name,
    if (contextWindow != null) 'contextWindow': contextWindow,
    'maxOutputTokens': maxOutputTokens,
    'supportsTools': supportsTools,
    'supportsVision': supportsVision,
    'supportsReasoning': supportsReasoning,
    if (inputPricePerMillion != null)
      'inputPricePerMillion': inputPricePerMillion,
    if (outputPricePerMillion != null)
      'outputPricePerMillion': outputPricePerMillion,
  };

  factory AiModelInfo.fromJson(Map<String, Object?> json) {
    final id = Json.asString(json['id'] ?? json['model'])?.trim() ?? '';
    final name = Json.asString(json['name'] ?? json['display_name'])?.trim();
    // Providers describe the same numbers differently: OpenAI-style endpoints
    // use camelCase, DeepSeek publishes snake_case plus modalities/effort
    // metadata, and a few gateways use the OpenAI SDK's `context_length`.
    final contextWindow =
        Json.asInt(json['contextWindow']) ??
        Json.asInt(json['context_window']) ??
        Json.asInt(json['context_length']) ??
        Json.asInt(json['max_context_length']);
    final maxOutputTokens =
        Json.asInt(json['maxOutputTokens']) ??
        Json.asInt(json['max_output_tokens']) ??
        Json.asInt(json['max_completion_tokens']);
    final modalities = Json.asList(
      json['input_modalities'],
    ).map((value) => value.toString().toLowerCase()).toSet();
    // `effort` is DeepSeek's declaration that the model has a thinking mode;
    // some OpenAI-compatible gateways use a plain boolean instead.
    final hasEffort =
        json['effort'] is Map && Json.asMap(json['effort']).isNotEmpty;
    return AiModelInfo(
      id: id,
      name: name == null || name.isEmpty || name == id ? null : name,
      contextWindow: contextWindow,
      maxOutputTokens: maxOutputTokens ?? 8192,
      supportsTools: Json.asBool(json['supportsTools'], fallback: true),
      supportsVision:
          Json.asBool(json['supportsVision']) || modalities.contains('image'),
      supportsReasoning: Json.asBool(json['supportsReasoning']) || hasEffort,
      inputPricePerMillion: Json.asDouble(json['inputPricePerMillion']),
      outputPricePerMillion: Json.asDouble(json['outputPricePerMillion']),
    );
  }
}

class AiProviderConfig {
  const AiProviderConfig({
    required this.id,
    required this.name,
    required this.protocol,
    required this.baseUrl,
    this.apiKey = '',
    this.defaultModel = '',
    this.fastModel,
    this.models = const [],
    this.headers = const {},
    this.enabled = true,
    this.contextWindow,
    this.maxOutputTokens = 8192,
    this.supportsTools = true,
    this.supportsStreaming = true,
    this.supportsReasoningContent = false,
    this.supportsStreamUsage = true,
    this.embeddingModel,
    this.extra = const {},
  });

  final String id;
  final String name;
  final AiProtocol protocol;
  final String baseUrl;
  final String apiKey;
  final String defaultModel;
  final String? fastModel;
  final List<AiModelInfo> models;
  final Map<String, String> headers;
  final bool enabled;
  final int? contextWindow;
  final int maxOutputTokens;
  final bool supportsTools;
  final bool supportsStreaming;
  final bool supportsReasoningContent;
  final bool supportsStreamUsage;
  final String? embeddingModel;
  final Map<String, Object?> extra;

  bool get isConfigured =>
      baseUrl.trim().isNotEmpty &&
      defaultModel.trim().isNotEmpty &&
      (protocol == AiProtocol.ollama || apiKey.trim().isNotEmpty);

  AiModelInfo? modelInfo(String? modelId) {
    final id = modelId ?? defaultModel;
    for (final model in models) {
      if (model.id == id) return model;
    }
    return null;
  }

  /// The window the app budgets against.
  ///
  /// A value the user typed in the provider settings always wins; then a model
  /// the provider declared; then a guess from the model name (a custom endpoint
  /// never declares anything, so falling straight to 128k made a 1M model look
  /// almost full).
  int get effectiveContextWindow {
    if (contextWindow != null) return contextWindow!;
    final declared = modelInfo(defaultModel)?.contextWindow;
    final guessed = ModelContextWindows.guess(defaultModel);
    // Model rows saved before the app knew that `/models` rarely publishes a
    // window carry the old 128k default. A name that clearly states a bigger
    // window ("DeepSeek-V4.1-Flash") wins over that legacy value; a real
    // declaration always wins over the guess.
    if (declared != null && declared != legacyContextWindow) return declared;
    if (guessed != null && (declared == null || guessed > declared)) {
      return guessed;
    }
    return declared ?? guessed ?? fallbackContextWindow;
  }

  static const int fallbackContextWindow = 128000;

  /// The default rows written before the window became optional carry.
  static const int legacyContextWindow = 128000;

  /// The output budget a specific model can actually use.
  ///
  /// Structured tasks (compaction, memory curation) must pass this instead of a
  /// small hard-coded number: on a reasoning model the reasoning tokens are
  /// billed against the same budget, so a forced tool call gets truncated
  /// mid-JSON and the caller silently falls back to a lossy heuristic.
  int maxOutputFor(String model) {
    final declared = modelInfo(model)?.maxOutputTokens;
    if (declared == null || declared <= 0) return maxOutputTokens;
    return declared;
  }

  int get effectiveMaxOutput => maxOutputFor(defaultModel);

  /// The base URL without a trailing slash or an accidentally pasted endpoint.
  ///
  /// People copy `.../v1/chat/completions` from a provider's example as often
  /// as they copy the bare host, so both forms have to work for every derived
  /// URL.
  String get apiBaseUrl {
    var base = baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.endsWith('/chat/completions')) {
      base = base.substring(0, base.length - '/chat/completions'.length);
    }
    if (base.endsWith('/responses')) {
      base = base.substring(0, base.length - '/responses'.length);
    }
    return base;
  }

  String get chatCompletionsUrl {
    final base = apiBaseUrl;
    if (protocol == AiProtocol.anthropic) {
      if (base.endsWith('/v1')) return '$base/messages';
      return '$base/v1/messages';
    }
    if (base.endsWith('/v1')) return '$base/chat/completions';
    return '$base/v1/chat/completions';
  }

  String get responsesUrl {
    final base = apiBaseUrl;
    if (base.endsWith('/v1')) return '$base/responses';
    return '$base/v1/responses';
  }

  /// Candidate URLs for listing models, in the order they should be tried.
  ///
  /// `/v1/models` is the OpenAI convention, but DeepSeek documents `/models`
  /// on the bare host and some self-hosted gateways only expose one of the
  /// two, so a 404 falls through to the other shape.
  List<String> get modelsUrls {
    final base = apiBaseUrl;
    if (base.endsWith('/models')) return [base];
    if (protocol == AiProtocol.anthropic) {
      return [if (base.endsWith('/v1')) '$base/models' else '$base/v1/models'];
    }
    if (base.endsWith('/v1')) return ['$base/models'];
    return ['$base/v1/models', '$base/models'];
  }

  AiProviderConfig copyWith({
    String? id,
    String? name,
    AiProtocol? protocol,
    String? baseUrl,
    String? apiKey,
    String? defaultModel,
    Object? fastModel = _unset,
    List<AiModelInfo>? models,
    Map<String, String>? headers,
    bool? enabled,
    Object? contextWindow = _unset,
    int? maxOutputTokens,
    bool? supportsTools,
    bool? supportsStreaming,
    bool? supportsReasoningContent,
    bool? supportsStreamUsage,
    Object? embeddingModel = _unset,
    Map<String, Object?>? extra,
  }) {
    return AiProviderConfig(
      id: id ?? this.id,
      name: name ?? this.name,
      protocol: protocol ?? this.protocol,
      baseUrl: baseUrl ?? this.baseUrl,
      apiKey: apiKey ?? this.apiKey,
      defaultModel: defaultModel ?? this.defaultModel,
      fastModel: fastModel == _unset ? this.fastModel : fastModel as String?,
      models: models ?? this.models,
      headers: headers ?? this.headers,
      enabled: enabled ?? this.enabled,
      contextWindow: contextWindow == _unset
          ? this.contextWindow
          : contextWindow as int?,
      maxOutputTokens: maxOutputTokens ?? this.maxOutputTokens,
      supportsTools: supportsTools ?? this.supportsTools,
      supportsStreaming: supportsStreaming ?? this.supportsStreaming,
      supportsReasoningContent:
          supportsReasoningContent ?? this.supportsReasoningContent,
      supportsStreamUsage: supportsStreamUsage ?? this.supportsStreamUsage,
      embeddingModel: embeddingModel == _unset
          ? this.embeddingModel
          : embeddingModel as String?,
      extra: extra ?? this.extra,
    );
  }

  Map<String, Object?> toJson({bool includeApiKey = false}) => {
    'id': id,
    'name': name,
    'protocol': protocol.name,
    'baseUrl': baseUrl,
    if (includeApiKey) 'apiKey': apiKey,
    'defaultModel': defaultModel,
    if (fastModel != null) 'fastModel': fastModel,
    'models': models.map((m) => m.toJson()).toList(),
    'headers': headers,
    'enabled': enabled,
    if (contextWindow != null) 'contextWindow': contextWindow,
    'maxOutputTokens': maxOutputTokens,
    'supportsTools': supportsTools,
    'supportsStreaming': supportsStreaming,
    'supportsReasoningContent': supportsReasoningContent,
    'supportsStreamUsage': supportsStreamUsage,
    if (embeddingModel != null) 'embeddingModel': embeddingModel,
    if (extra.isNotEmpty) 'extra': extra,
  };

  factory AiProviderConfig.fromJson(Map<String, Object?> json) =>
      AiProviderConfig(
        id: (json['id'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
        protocol: AiProtocol.values.firstWhere(
          (p) => p.name == json['protocol'],
          orElse: () => AiProtocol.openaiCompatible,
        ),
        baseUrl: (json['baseUrl'] ?? '').toString(),
        apiKey: (json['apiKey'] ?? '').toString(),
        defaultModel: (json['defaultModel'] ?? '').toString(),
        fastModel: json['fastModel'] as String?,
        models: Json.asList(json['models'])
            .whereType<Map>()
            .map((e) => AiModelInfo.fromJson(Json.asMap(e)))
            .toList(),
        headers: Json.asMap(
          json['headers'],
        ).map((k, v) => MapEntry(k.toString(), v.toString())),
        enabled: Json.asBool(json['enabled'], fallback: true),
        contextWindow: Json.asInt(json['contextWindow']),
        maxOutputTokens: Json.asInt(json['maxOutputTokens']) ?? 8192,
        supportsTools: Json.asBool(json['supportsTools'], fallback: true),
        supportsStreaming: Json.asBool(
          json['supportsStreaming'],
          fallback: true,
        ),
        supportsReasoningContent: Json.asBool(json['supportsReasoningContent']),
        supportsStreamUsage: Json.asBool(
          json['supportsStreamUsage'],
          fallback: true,
        ),
        embeddingModel: json['embeddingModel'] as String?,
        extra: Json.asMap(json['extra']),
      );
}

class AiProviderPresets {
  AiProviderPresets._();

  static AiProviderConfig deepSeek() => const AiProviderConfig(
    id: 'deepseek',
    name: 'DeepSeek',
    protocol: AiProtocol.openaiCompatible,
    baseUrl: 'https://api.deepseek.com',
    // `deepseek-chat` is still accepted as an alias, but `/models` now lists
    // these two concrete models; the preset mirrors what the API actually
    // returns so the first request and the fetched list agree.
    defaultModel: 'deepseek-flash',
    fastModel: 'deepseek-flash',
    supportsReasoningContent: true,
    models: [
      AiModelInfo(
        id: 'deepseek-flash',
        name: 'DeepSeek-V4.1-Flash',
        contextWindow: 1048576,
        maxOutputTokens: 393216,
        supportsTools: true,
        supportsVision: true,
        supportsReasoning: true,
      ),
      AiModelInfo(
        id: 'deepseek-v4-pro',
        name: 'DeepSeek-V4-Pro',
        contextWindow: 1048576,
        maxOutputTokens: 393216,
        supportsTools: true,
        supportsReasoning: true,
      ),
    ],
  );

  static AiProviderConfig openAi() => const AiProviderConfig(
    id: 'openai',
    name: 'OpenAI',
    protocol: AiProtocol.openAiResponses,
    baseUrl: 'https://api.openai.com',
    defaultModel: 'gpt-6.2-sol',
    fastModel: 'gpt-6.1-terra',
    models: [
      AiModelInfo(
        id: 'gpt-6.2-sol',
        name: 'GPT-6.2 Sol',
        contextWindow: 1050000,
        maxOutputTokens: 128000,
        supportsVision: true,
        supportsReasoning: true,
        inputPricePerMillion: 2,
        outputPricePerMillion: 10,
      ),
      AiModelInfo(
        id: 'gpt-6.1-terra',
        name: 'GPT-6.1 Terra',
        contextWindow: 1050000,
        maxOutputTokens: 128000,
        supportsVision: true,
        supportsReasoning: true,
        inputPricePerMillion: 1,
        outputPricePerMillion: 5,
      ),
      AiModelInfo(
        id: 'gpt-6-luna',
        name: 'GPT-6 Luna',
        contextWindow: 1050000,
        maxOutputTokens: 128000,
        supportsVision: true,
        supportsReasoning: true,
        inputPricePerMillion: 0.1,
        outputPricePerMillion: 0.5,
      ),
      AiModelInfo(
        id: 'gpt-6.3-astra',
        name: 'GPT-6.3 Astra',
        contextWindow: 1050000,
        maxOutputTokens: 128000,
        supportsVision: true,
        supportsReasoning: true,
        inputPricePerMillion: 8,
        outputPricePerMillion: 40,
      ),
    ],
  );

  static AiProviderConfig anthropic() => const AiProviderConfig(
    id: 'anthropic',
    name: 'Anthropic',
    protocol: AiProtocol.anthropic,
    baseUrl: 'https://api.anthropic.com',
    defaultModel: 'claude-sonnet-5-6',
    fastModel: 'claude-haiku-5-5',
    models: [
      AiModelInfo(
        id: 'claude-sonnet-5-6',
        name: 'Claude Sonnet 5.6',
        contextWindow: 1000000,
        maxOutputTokens: 128000,
        supportsVision: true,
        supportsReasoning: true,
      ),
      AiModelInfo(
        id: 'claude-opus-5-6',
        name: 'Claude Opus 5.6',
        contextWindow: 1000000,
        maxOutputTokens: 128000,
        supportsVision: true,
        supportsReasoning: true,
      ),
      AiModelInfo(
        id: 'claude-haiku-5-5',
        name: 'Claude Haiku 5.5',
        contextWindow: 1000000,
        maxOutputTokens: 128000,
        supportsVision: true,
        supportsReasoning: true,
      ),
      AiModelInfo(
        id: 'claude-fable-5-2',
        name: 'Claude Fable 5.2',
        contextWindow: 1000000,
        maxOutputTokens: 128000,
        supportsVision: true,
        supportsReasoning: true,
      ),
    ],
  );

  /// Moves an Anthropic preset saved before the Claude 5 release off the
  /// retired Sonnet 4.5 default. The user's own model choice is left alone.
  static AiProviderConfig? migrateStoredAnthropic(AiProviderConfig provider) {
    if (provider.protocol != AiProtocol.anthropic ||
        provider.id != 'anthropic') {
      return null;
    }
    const retiredDefaults = {'claude-sonnet-4-5', 'claude-sonnet-4-5-20250929'};
    if (!retiredDefaults.contains(provider.defaultModel.trim())) return null;

    final preset = anthropic();
    const oldFastModels = {'claude-haiku-4-5', 'claude-haiku-4-5-20251001'};
    var next = provider.copyWith(
      defaultModel: preset.defaultModel,
      fastModel:
          provider.fastModel == null ||
              oldFastModels.contains(provider.fastModel!.trim())
          ? preset.fastModel
          : provider.fastModel,
    );

    final stockOldList =
        provider.models.length == 2 &&
        provider.models.any((model) => model.id == 'claude-sonnet-4-5') &&
        provider.models.any((model) => model.id == 'claude-haiku-4-5');
    if (stockOldList || provider.models.isEmpty) {
      next = next.copyWith(models: preset.models);
    } else {
      final models = [
        for (final model in provider.models)
          if (!retiredDefaults.contains(model.id)) model,
      ];
      final present = {for (final model in models) model.id};
      for (final model in preset.models) {
        if (!present.contains(model.id)) models.add(model);
      }
      next = next.copyWith(models: models);
    }
    return next;
  }

  /// Moves the built-in OpenAI provider saved with the old Chat Completions
  /// preset to the native Responses API.
  ///
  /// Only the stock `gpt-5.1` / `gpt-5-mini` provider is migrated. A model the
  /// user chose deliberately, or a custom OpenAI-compatible endpoint, is left
  /// untouched.
  static AiProviderConfig? migrateStoredOpenAi(AiProviderConfig provider) {
    if (provider.id != 'openai' ||
        provider.protocol != AiProtocol.openaiCompatible) {
      return null;
    }
    final host = Uri.tryParse(provider.baseUrl.trim())?.host.toLowerCase();
    if (host != 'api.openai.com') return null;

    const retiredDefaults = {'gpt-5.1', 'gpt-5-mini'};
    if (!retiredDefaults.contains(provider.defaultModel.trim())) return null;

    final preset = openAi();
    const oldFastModels = {'gpt-5-mini', 'gpt-5.1'};
    var next = provider.copyWith(
      protocol: AiProtocol.openAiResponses,
      defaultModel: preset.defaultModel,
      fastModel:
          provider.fastModel == null ||
              oldFastModels.contains(provider.fastModel!.trim())
          ? preset.fastModel
          : provider.fastModel,
    );

    final stockOldList =
        provider.models.length == 2 &&
        provider.models.any((model) => model.id == 'gpt-5.1') &&
        provider.models.any((model) => model.id == 'gpt-5-mini');
    if (stockOldList || provider.models.isEmpty) {
      next = next.copyWith(models: preset.models);
    } else {
      final models = [
        for (final model in provider.models)
          if (!retiredDefaults.contains(model.id)) model,
      ];
      final present = {for (final model in models) model.id};
      for (final model in preset.models) {
        if (!present.contains(model.id)) models.add(model);
      }
      next = next.copyWith(models: models);
    }
    return next;
  }

  static AiProviderConfig ollama() => const AiProviderConfig(
    id: 'ollama',
    name: 'Ollama（本地）',
    protocol: AiProtocol.ollama,
    baseUrl: 'http://127.0.0.1:11434',
    defaultModel: 'qwen3:8b',
    models: [
      AiModelInfo(
        id: 'qwen3:8b',
        name: 'Qwen3 8B',
        contextWindow: 32768,
        maxOutputTokens: 8192,
        supportsTools: true,
      ),
      AiModelInfo(
        id: 'llama3.1:8b',
        name: 'Llama 3.1 8B',
        contextWindow: 131072,
        maxOutputTokens: 8192,
        supportsTools: true,
      ),
    ],
  );

  static AiProviderConfig openAiCompatible() => const AiProviderConfig(
    id: 'custom',
    name: '自定义（OpenAI 兼容）',
    protocol: AiProtocol.openaiCompatible,
    baseUrl: 'https://api.example.com',
    defaultModel: '',
    models: [],
  );

  static List<AiProviderConfig> all() => [
    deepSeek(),
    openAi(),
    anthropic(),
    ollama(),
    openAiCompatible(),
  ];
}

/// Context sizes for the models people commonly point the app at.
///
/// Only used when neither the user nor the provider said anything; it is a
/// best-effort prefix match, and the provider settings always override it.
abstract final class ModelContextWindows {
  static const List<(String, int)> _rules = [
    ('deepseek-v4', 1000000),
    ('deepseek-flash', 1000000),
    ('deepseek-v3.2', 1000000),
    ('deepseek-v3', 1000000),
    ('deepseek-chat', 1000000),
    ('deepseek-reasoner', 1000000),
    ('deepseek', 1000000),
    ('gpt-5', 1000000),
    ('gpt-4.1', 1047576),
    ('gpt-4o', 128000),
    ('gpt-4', 128000),
    ('claude', 1000000),
    ('gemini', 1048576),
    ('kimi', 256000),
    ('moonshot', 256000),
    ('qwen', 131072),
    ('llama', 131072),
    ('mistral', 131072),
    ('glm', 128000),
  ];

  /// Best-effort window for a model id, or null when nothing is recognised.
  static int? guess(String? modelId) {
    final id = (modelId ?? '').trim().toLowerCase();
    if (id.isEmpty) return null;
    if (id.startsWith('o3') || id.startsWith('o4')) return 200000;
    for (final (prefix, window) in _rules) {
      if (id.contains(prefix)) return window;
    }
    return null;
  }

  /// Parses what the user typed into the provider settings.
  ///
  /// Accepts plain token counts and the shorthand people actually write:
  /// `1m`, `128k`, `200_000`, `400,000`.
  static int? parse(String? raw) {
    final text = (raw ?? '').trim().toLowerCase().replaceAll(
      RegExp(r'[_\s,]'),
      '',
    );
    if (text.isEmpty) return null;
    final match = RegExp(r'^(\d+(?:\.\d+)?)([km])?$').firstMatch(text);
    if (match == null) return null;
    final value = double.tryParse(match.group(1) ?? '');
    if (value == null || value <= 0) return null;
    final unit = match.group(2);
    final tokens = unit == 'm'
        ? value * 1000000
        : unit == 'k'
        ? value * 1000
        : value;
    return tokens.round();
  }

  /// Short label for settings copy: 1M, 400k, 128k.
  static String label(int tokens) {
    // Providers publish rounded powers of two (1,048,576) as often as round
    // decimal numbers; both read as "1M" rather than "1048.6k".
    if (tokens >= 1000000) {
      final value = tokens / 1000000;
      final rounded = value.roundToDouble();
      if ((value - rounded).abs() < 0.05) return '${rounded.toInt()}M';
      return '${value.toStringAsFixed(1)}M';
    }
    if (tokens >= 1000) {
      final value = tokens / 1000;
      return '${value == value.roundToDouble() ? value.round() : value.toStringAsFixed(1)}k';
    }
    return '$tokens';
  }
}

const _unset = Object();
