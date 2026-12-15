// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import '../core/json.dart';
import 'ai_provider.dart';
import 'note.dart';
import 'media_format_mode.dart';
import 'transcription_language.dart';

class AppSettings {
  const AppSettings({
    this.providers = const [],
    this.activeProviderId,
    this.themeMode = 'system',
    this.locale = 'zh',
    this.onboardingComplete = false,
    this.assistantOpen = false,
    this.immersive = false,
    this.navCollapsed = false,
    this.noteListWidth = 320,
    this.assistantWidth = 400,
    this.lastNoteId,
    this.memoryEnabled = true,
    this.memoryWriteMode = 'auto',
    this.memoryRecallLimit = 8,
    this.ragEnabled = true,
    this.embeddingMode = 'local',
    this.embeddingModel,
    this.localEmbeddingVariant,
    this.ragTopK = 8,
    this.autoExtractEvents = true,
    this.approvalMode = 'risky',
    this.shellEnabled = false,
    this.networkToolsEnabled = true,
    this.agentMaxTurns = 24,
    this.agentTokenBudget = 90000,
    this.defaultAgentId = 'general',
    this.showThinking = true,
    this.fontScale = 1.0,
    this.reduceMotion = false,
    this.customInstructions,
    this.mediaModel = 'base',
    this.mediaFormatMode = MediaFormatModes.smart,
    this.mediaTimestamps = false,
    this.mediaGpu = true,
    this.transcriptionLanguage = 'zh',
    this.cookieBrowser,
    this.autoInstallTools = true,
    this.notificationsEnabled = true,
    this.calendarProvider = 'system',
    this.defaultReminderOffset = 30,
    this.analyticsEnabled = false,
    this.autoTitle = true,
    this.autoCheckUpdate = true,
    this.autoStart = true,
    this.acknowledgedAnnouncements = const [],
    this.mutedAnnouncements = const [],
    this.defaultNoteFormat = NoteFormat.plainText,
    this.exportDirectory = '',
    this.editorMode = 'preview',
    this.hybridSearch = true,
    this.contextCompaction = true,
    this.multiAgentEnabled = true,
    this.extra = const {},
  });

  final List<AiProviderConfig> providers;
  final String? activeProviderId;
  final String themeMode;
  final String locale;
  final bool onboardingComplete;
  final bool assistantOpen;
  final bool immersive;
  final bool navCollapsed;
  final double noteListWidth;
  final double assistantWidth;
  final String? lastNoteId;

  // Memory
  final bool memoryEnabled;
  final String memoryWriteMode;
  final int memoryRecallLimit;

  // RAG
  final bool ragEnabled;
  final String embeddingMode;
  final String? embeddingModel;

  /// Selected local ONNX variant (`fp16`, `quantized`, `q4`). Null means the
  /// service picks the installed variant or the recommended default.
  final String? localEmbeddingVariant;
  final int ragTopK;
  final bool hybridSearch;

  // Agent
  final bool autoExtractEvents;
  final String approvalMode;
  final bool shellEnabled;
  final bool networkToolsEnabled;
  final int agentMaxTurns;
  final int agentTokenBudget;
  final String defaultAgentId;
  final bool showThinking;
  final bool contextCompaction;
  final bool multiAgentEnabled;
  final String? customInstructions;

  // UI
  final double fontScale;
  final bool reduceMotion;
  final bool autoTitle;

  /// Check GitHub Releases once per launch and surface a new version in
  /// Settings → About.
  final bool autoCheckUpdate;

  /// Start silently at login (in the tray) so reminders and automations keep
  /// running without a window. Defaults to on for new and existing users;
  /// turning it off stops all background reminders once the app is closed.
  final bool autoStart;

  /// Keys of announcements the user dismissed with 「知道了」 for a specific
  /// id+version. A future feed revision with a new version can show again.
  final List<String> acknowledgedAnnouncements;

  /// Stable announcement identities the user chose 「不再提醒」 for. These
  /// stay hidden across future app and feed versions.
  final List<String> mutedAnnouncements;

  /// Format used by the new-note button and ⌘N. Plain text is the default so
  /// a fresh note does not turn typed asterisks into accidental formatting.
  final NoteFormat defaultNoteFormat;

  /// Where exported PDFs/archives go; empty means the system Downloads folder.
  final String exportDirectory;

  /// How the note editor lays out: `write`, `split` or `preview`. Notes open in
  /// reading mode by default so a note you open is a note you can read; the
  /// choice sticks across navigation and relaunches instead of snapping back
  /// to split view every time the workspace is rebuilt.
  final String editorMode;

  // Media
  final String mediaModel;
  final String mediaFormatMode;
  final bool mediaTimestamps;
  final bool mediaGpu;

  /// Whisper language code used when the caller does not override it. Chinese
  /// is the default because whisper-cli otherwise falls back to English and
  /// mislabels Chinese audio when the first seconds are silent.
  final String transcriptionLanguage;
  final String? cookieBrowser;
  final bool autoInstallTools;

  // Integrations
  final bool notificationsEnabled;
  final String calendarProvider;
  final int defaultReminderOffset;
  final bool analyticsEnabled;

  final Map<String, Object?> extra;

  AiProviderConfig? get activeProvider {
    for (final provider in providers) {
      if (provider.id == activeProviderId) return provider;
    }
    for (final provider in providers) {
      if (provider.enabled && provider.isConfigured) return provider;
    }
    return null;
  }

  bool get hasProvider => activeProvider != null;

  AiProviderConfig? get fastProvider {
    final active = activeProvider;
    if (active == null) return null;
    if (active.fastModel == null || active.fastModel!.isEmpty) return active;
    return active.copyWith(defaultModel: active.fastModel);
  }

  AppSettings copyWith({
    List<AiProviderConfig>? providers,
    Object? activeProviderId = _unset,
    String? themeMode,
    String? locale,
    bool? onboardingComplete,
    bool? assistantOpen,
    bool? immersive,
    bool? navCollapsed,
    double? noteListWidth,
    double? assistantWidth,
    Object? lastNoteId = _unset,
    bool? memoryEnabled,
    String? memoryWriteMode,
    int? memoryRecallLimit,
    bool? ragEnabled,
    String? embeddingMode,
    Object? embeddingModel = _unset,
    Object? localEmbeddingVariant = _unset,
    int? ragTopK,
    bool? hybridSearch,
    bool? autoExtractEvents,
    String? approvalMode,
    bool? shellEnabled,
    bool? networkToolsEnabled,
    int? agentMaxTurns,
    int? agentTokenBudget,
    String? defaultAgentId,
    bool? showThinking,
    bool? contextCompaction,
    bool? multiAgentEnabled,
    Object? customInstructions = _unset,
    double? fontScale,
    bool? reduceMotion,
    bool? autoTitle,
    bool? autoCheckUpdate,
    bool? autoStart,
    List<String>? acknowledgedAnnouncements,
    List<String>? mutedAnnouncements,
    NoteFormat? defaultNoteFormat,
    String? exportDirectory,
    String? editorMode,
    String? mediaModel,
    String? mediaFormatMode,
    bool? mediaTimestamps,
    bool? mediaGpu,
    String? transcriptionLanguage,
    Object? cookieBrowser = _unset,
    bool? autoInstallTools,
    bool? notificationsEnabled,
    String? calendarProvider,
    int? defaultReminderOffset,
    bool? analyticsEnabled,
    Map<String, Object?>? extra,
  }) {
    return AppSettings(
      providers: providers ?? this.providers,
      activeProviderId: activeProviderId == _unset
          ? this.activeProviderId
          : activeProviderId as String?,
      themeMode: themeMode ?? this.themeMode,
      locale: locale ?? this.locale,
      onboardingComplete: onboardingComplete ?? this.onboardingComplete,
      assistantOpen: assistantOpen ?? this.assistantOpen,
      immersive: immersive ?? this.immersive,
      navCollapsed: navCollapsed ?? this.navCollapsed,
      noteListWidth: noteListWidth ?? this.noteListWidth,
      assistantWidth: assistantWidth ?? this.assistantWidth,
      lastNoteId: lastNoteId == _unset
          ? this.lastNoteId
          : lastNoteId as String?,
      memoryEnabled: memoryEnabled ?? this.memoryEnabled,
      memoryWriteMode: memoryWriteMode ?? this.memoryWriteMode,
      memoryRecallLimit: memoryRecallLimit ?? this.memoryRecallLimit,
      ragEnabled: ragEnabled ?? this.ragEnabled,
      embeddingMode: embeddingMode ?? this.embeddingMode,
      embeddingModel: embeddingModel == _unset
          ? this.embeddingModel
          : embeddingModel as String?,
      localEmbeddingVariant: localEmbeddingVariant == _unset
          ? this.localEmbeddingVariant
          : localEmbeddingVariant as String?,
      ragTopK: ragTopK ?? this.ragTopK,
      hybridSearch: hybridSearch ?? this.hybridSearch,
      autoExtractEvents: autoExtractEvents ?? this.autoExtractEvents,
      approvalMode: approvalMode ?? this.approvalMode,
      shellEnabled: shellEnabled ?? this.shellEnabled,
      networkToolsEnabled: networkToolsEnabled ?? this.networkToolsEnabled,
      agentMaxTurns: agentMaxTurns ?? this.agentMaxTurns,
      agentTokenBudget: agentTokenBudget ?? this.agentTokenBudget,
      defaultAgentId: defaultAgentId ?? this.defaultAgentId,
      showThinking: showThinking ?? this.showThinking,
      contextCompaction: contextCompaction ?? this.contextCompaction,
      multiAgentEnabled: multiAgentEnabled ?? this.multiAgentEnabled,
      customInstructions: customInstructions == _unset
          ? this.customInstructions
          : customInstructions as String?,
      fontScale: fontScale ?? this.fontScale,
      reduceMotion: reduceMotion ?? this.reduceMotion,
      autoTitle: autoTitle ?? this.autoTitle,
      autoCheckUpdate: autoCheckUpdate ?? this.autoCheckUpdate,
      autoStart: autoStart ?? this.autoStart,
      acknowledgedAnnouncements:
          acknowledgedAnnouncements ?? this.acknowledgedAnnouncements,
      mutedAnnouncements: mutedAnnouncements ?? this.mutedAnnouncements,
      defaultNoteFormat: defaultNoteFormat ?? this.defaultNoteFormat,
      exportDirectory: exportDirectory ?? this.exportDirectory,
      editorMode: editorMode ?? this.editorMode,
      mediaModel: mediaModel ?? this.mediaModel,
      mediaFormatMode: mediaFormatMode ?? this.mediaFormatMode,
      mediaTimestamps: mediaTimestamps ?? this.mediaTimestamps,
      mediaGpu: mediaGpu ?? this.mediaGpu,
      transcriptionLanguage:
          transcriptionLanguage ?? this.transcriptionLanguage,
      cookieBrowser: cookieBrowser == _unset
          ? this.cookieBrowser
          : cookieBrowser as String?,
      autoInstallTools: autoInstallTools ?? this.autoInstallTools,
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      calendarProvider: calendarProvider ?? this.calendarProvider,
      defaultReminderOffset:
          defaultReminderOffset ?? this.defaultReminderOffset,
      analyticsEnabled: analyticsEnabled ?? this.analyticsEnabled,
      extra: extra ?? this.extra,
    );
  }

  Map<String, Object?> toJson() => {
    'providers': providers.map((p) => p.toJson()).toList(),
    'activeProviderId': activeProviderId,
    'themeMode': themeMode,
    'locale': locale,
    'onboardingComplete': onboardingComplete,
    'assistantOpen': assistantOpen,
    'immersive': immersive,
    'navCollapsed': navCollapsed,
    'noteListWidth': noteListWidth,
    'assistantWidth': assistantWidth,
    'lastNoteId': lastNoteId,
    'memoryEnabled': memoryEnabled,
    'memoryWriteMode': memoryWriteMode,
    'memoryRecallLimit': memoryRecallLimit,
    'ragEnabled': ragEnabled,
    'embeddingMode': embeddingMode,
    'embeddingModel': embeddingModel,
    'localEmbeddingVariant': localEmbeddingVariant,
    'ragTopK': ragTopK,
    'hybridSearch': hybridSearch,
    'autoExtractEvents': autoExtractEvents,
    'approvalMode': approvalMode,
    'shellEnabled': shellEnabled,
    'networkToolsEnabled': networkToolsEnabled,
    'agentMaxTurns': agentMaxTurns,
    'agentTokenBudget': agentTokenBudget,
    'defaultAgentId': defaultAgentId,
    'showThinking': showThinking,
    'contextCompaction': contextCompaction,
    'multiAgentEnabled': multiAgentEnabled,
    'customInstructions': customInstructions,
    'fontScale': fontScale,
    'reduceMotion': reduceMotion,
    'autoTitle': autoTitle,
    'autoCheckUpdate': autoCheckUpdate,
    'autoStart': autoStart,
    'acknowledgedAnnouncements': acknowledgedAnnouncements,
    'mutedAnnouncements': mutedAnnouncements,
    'defaultNoteFormat': defaultNoteFormat.name,
    'exportDirectory': exportDirectory,
    'editorMode': editorMode,
    'mediaModel': mediaModel,
    'mediaFormatMode': mediaFormatMode,
    'mediaTimestamps': mediaTimestamps,
    'mediaGpu': mediaGpu,
    'transcriptionLanguage': transcriptionLanguage,
    'cookieBrowser': cookieBrowser,
    'autoInstallTools': autoInstallTools,
    'notificationsEnabled': notificationsEnabled,
    'calendarProvider': calendarProvider,
    'defaultReminderOffset': defaultReminderOffset,
    'analyticsEnabled': analyticsEnabled,
    'extra': extra,
  };

  factory AppSettings.fromJson(Map<String, Object?> json) {
    final providers = Json.asList(json['providers'])
        .whereType<Map>()
        .map((e) => AiProviderConfig.fromJson(Json.asMap(e)))
        .toList();
    return AppSettings(
      providers: providers,
      activeProviderId: json['activeProviderId'] as String?,
      themeMode: (json['themeMode'] ?? 'system').toString(),
      locale: (json['locale'] ?? 'zh').toString(),
      onboardingComplete: Json.asBool(json['onboardingComplete']),
      assistantOpen: Json.asBool(json['assistantOpen']),
      immersive: Json.asBool(json['immersive']),
      navCollapsed: Json.asBool(json['navCollapsed']),
      noteListWidth: Json.asDouble(json['noteListWidth']) ?? 320,
      assistantWidth: Json.asDouble(json['assistantWidth']) ?? 400,
      lastNoteId: json['lastNoteId'] as String?,
      memoryEnabled: Json.asBool(json['memoryEnabled'], fallback: true),
      memoryWriteMode: (json['memoryWriteMode'] ?? 'auto').toString(),
      memoryRecallLimit: Json.asInt(json['memoryRecallLimit']) ?? 8,
      ragEnabled: Json.asBool(json['ragEnabled'], fallback: true),
      embeddingMode: (json['embeddingMode'] ?? 'local').toString(),
      embeddingModel: json['embeddingModel'] as String?,
      localEmbeddingVariant: json['localEmbeddingVariant'] as String?,
      ragTopK: Json.asInt(json['ragTopK']) ?? 8,
      hybridSearch: Json.asBool(json['hybridSearch'], fallback: true),
      autoExtractEvents: Json.asBool(json['autoExtractEvents'], fallback: true),
      approvalMode: (json['approvalMode'] ?? 'risky').toString(),
      shellEnabled: Json.asBool(json['shellEnabled']),
      networkToolsEnabled: Json.asBool(
        json['networkToolsEnabled'],
        fallback: true,
      ),
      agentMaxTurns: Json.asInt(json['agentMaxTurns']) ?? 24,
      agentTokenBudget: Json.asInt(json['agentTokenBudget']) ?? 90000,
      defaultAgentId: (json['defaultAgentId'] ?? 'general').toString(),
      showThinking: Json.asBool(json['showThinking'], fallback: true),
      contextCompaction: Json.asBool(json['contextCompaction'], fallback: true),
      multiAgentEnabled: Json.asBool(json['multiAgentEnabled'], fallback: true),
      customInstructions: json['customInstructions'] as String?,
      fontScale: Json.asDouble(json['fontScale']) ?? 1.0,
      reduceMotion: Json.asBool(json['reduceMotion']),
      autoTitle: Json.asBool(json['autoTitle'], fallback: true),
      autoCheckUpdate: Json.asBool(json['autoCheckUpdate'], fallback: true),
      autoStart: Json.asBool(json['autoStart'], fallback: true),
      acknowledgedAnnouncements: _stringList(json['acknowledgedAnnouncements']),
      mutedAnnouncements: _stringList(json['mutedAnnouncements']),
      defaultNoteFormat: NoteFormat.values.firstWhere(
        (format) => format.name == json['defaultNoteFormat'],
        orElse: () => NoteFormat.plainText,
      ),
      exportDirectory: (json['exportDirectory'] ?? '').toString(),
      // Unknown or missing values fall back to preview: reading is the safe
      // default and matches a first launch.
      editorMode: switch ((json['editorMode'] ?? '').toString()) {
        'write' => 'write',
        'split' => 'split',
        _ => 'preview',
      },
      mediaModel: (json['mediaModel'] ?? 'base').toString(),
      mediaFormatMode: MediaFormatModes.normalize(
        json['mediaFormatMode']?.toString(),
      ),
      mediaTimestamps: Json.asBool(json['mediaTimestamps'], fallback: false),
      mediaGpu: Json.asBool(json['mediaGpu'], fallback: true),
      transcriptionLanguage: normalizeTranscriptionLanguage(
        json['transcriptionLanguage']?.toString(),
      ),
      cookieBrowser: json['cookieBrowser'] as String?,
      autoInstallTools: Json.asBool(json['autoInstallTools'], fallback: true),
      notificationsEnabled: Json.asBool(
        json['notificationsEnabled'],
        fallback: true,
      ),
      calendarProvider: (json['calendarProvider'] ?? 'system').toString(),
      defaultReminderOffset: Json.asInt(json['defaultReminderOffset']) ?? 30,
      analyticsEnabled: Json.asBool(json['analyticsEnabled']),
      extra: Json.asMap(json['extra']),
    );
  }

  static List<String> _stringList(Object? raw) {
    if (raw is! List) return const [];
    final values = <String>[];
    for (final item in raw) {
      final value = item?.toString().trim() ?? '';
      if (value.isNotEmpty && !values.contains(value)) values.add(value);
    }
    return values;
  }

  factory AppSettings.initial() {
    // Do not pre-create provider entries. The old list seeded five presets, so
    // a fresh install looked like five usable AI services were already
    // configured. The AI settings screen offers the same presets as a template
    // gallery; onboarding upserts the one the user actually configures.
    return AppSettings();
  }
}

const _unset = Object();
