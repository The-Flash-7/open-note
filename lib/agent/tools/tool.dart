// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../../core/cancellation.dart';
import '../../domain/attachment.dart';
import '../../domain/note.dart';
import '../../domain/tool_call.dart';
import 'tool_deps.dart';

enum ToolRisk { low, medium, high }

enum ToolSource { builtin, skill, mcp, plugin, subagent }

class ToolProgress {
  const ToolProgress(this.message, {this.fraction});
  final String message;
  final double? fraction;
}

typedef ToolHandler =
    Future<ToolResult> Function(
      ToolContext context,
      Map<String, dynamic> arguments,
    );

class ToolDefinition {
  const ToolDefinition({
    required this.name,
    required this.description,
    required this.inputSchema,
    required this.handler,
    this.displayName,
    this.risk = ToolRisk.low,
    this.source = ToolSource.builtin,
    this.category = 'general',
    this.readOnly = false,
    this.concurrencySafe = true,
    this.requiresApproval = false,
    this.timeout = const Duration(seconds: 60),
    this.enabled = true,
    this.hidden = false,
  });

  final String name;
  final String description;
  final Map<String, Object?> inputSchema;
  final ToolHandler handler;
  final String? displayName;
  final ToolRisk risk;
  final ToolSource source;
  final String category;
  final bool readOnly;
  final bool concurrencySafe;
  final bool requiresApproval;
  final Duration timeout;
  final bool enabled;
  final bool hidden;

  String get label => displayName ?? name;

  bool get isDestructive => risk == ToolRisk.high;

  ToolDefinition copyWith({
    String? description,
    Map<String, Object?>? inputSchema,
    ToolHandler? handler,
    ToolRisk? risk,
    bool? enabled,
  }) {
    return ToolDefinition(
      name: name,
      description: description ?? this.description,
      inputSchema: inputSchema ?? this.inputSchema,
      handler: handler ?? this.handler,
      displayName: displayName,
      risk: risk ?? this.risk,
      source: source,
      category: category,
      readOnly: readOnly,
      concurrencySafe: concurrencySafe,
      requiresApproval: requiresApproval,
      timeout: timeout,
      enabled: enabled ?? this.enabled,
      hidden: hidden,
    );
  }
}

class ToolContext {
  ToolContext({
    required this.dependencies,
    required this.runId,
    required this.conversationId,
    required this.userMessage,
    this.currentNote,
    this.mode = 'agent',
    this.cancellationToken,
    this.isSubAgent = false,
    this.subagentDepth = 0,
    this.onProgress,
    this.onNotice,
  });

  final ToolDependencies dependencies;
  final String runId;
  final String conversationId;
  final String userMessage;
  final Note? currentNote;
  final String mode;
  final CancellationToken? cancellationToken;
  final bool isSubAgent;
  final int subagentDepth;
  final void Function(ToolProgress progress)? onProgress;
  final void Function(String message, {String level})? onNotice;

  void progress(String message, {double? fraction}) {
    onProgress?.call(ToolProgress(message, fraction: fraction));
  }

  void notice(String message, {String level = 'info'}) {
    onNotice?.call(message, level: level);
  }
}

class ToolResult {
  const ToolResult({
    required this.ok,
    required this.content,
    this.data,
    this.citations = const [],
    this.artifacts = const [],
    this.meta = const {},
    this.error,
    this.duration = Duration.zero,
  });

  final bool ok;

  /// Text handed back to the model. Keep this compact; rich payloads belong in
  /// [data] and are rendered by the UI.
  final String content;
  final Object? data;
  final List<Citation> citations;
  final List<Artifact> artifacts;
  final Map<String, Object?> meta;
  final String? error;
  final Duration duration;

  factory ToolResult.ok({
    required String content,
    Object? data,
    List<Citation> citations = const [],
    List<Artifact> artifacts = const [],
    Map<String, Object?> meta = const {},
  }) => ToolResult(
    ok: true,
    content: content,
    data: data,
    citations: citations,
    artifacts: artifacts,
    meta: meta,
  );

  factory ToolResult.error(String message, {String? code}) => ToolResult(
    ok: false,
    content: message,
    error: message,
    meta: {if (code != null) 'code': code},
  );

  ToolResult withDuration(Duration value) => ToolResult(
    ok: ok,
    content: content,
    data: data,
    citations: citations,
    artifacts: artifacts,
    meta: meta,
    error: error,
    duration: value,
  );

  Map<String, Object?> toUiJson() => {
    'ok': ok,
    'content': content,
    if (data != null) 'data': data,
    if (citations.isNotEmpty)
      'citations': citations.map((c) => c.toJson()).toList(),
    if (artifacts.isNotEmpty)
      'artifacts': artifacts.map((a) => a.toJson()).toList(),
    if (meta.isNotEmpty) 'meta': meta,
    if (error != null) 'error': error,
    'durationMs': duration.inMilliseconds,
  };
}
