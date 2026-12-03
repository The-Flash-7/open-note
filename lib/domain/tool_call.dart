// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../core/json.dart';

enum ToolCallStatus {
  pending,
  awaitingApproval,
  running,
  success,
  error,
  denied,
  cancelled,
}

class ToolCall {
  const ToolCall({
    required this.id,
    required this.name,
    required this.argumentsJson,
  });

  final String id;
  final String name;
  final String argumentsJson;

  Map<String, dynamic> get arguments => Json.decodeMap(argumentsJson);

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'arguments': argumentsJson,
  };

  factory ToolCall.fromJson(Map<String, Object?> json) => ToolCall(
    id: (json['id'] ?? '').toString(),
    name: (json['name'] ?? json['tool'] ?? '').toString(),
    argumentsJson: _argumentsString(json['arguments'] ?? json['args']),
  );

  static String _argumentsString(Object? value) {
    if (value == null) return '{}';
    if (value is String) return value.isEmpty ? '{}' : value;
    return Json.encode(value);
  }
}

class Citation {
  const Citation({
    required this.noteId,
    this.chunkId,
    required this.title,
    required this.snippet,
    this.score = 0,
    this.source = 'note',
  });

  final String noteId;
  final String? chunkId;
  final String title;
  final String snippet;
  final double score;
  final String source;

  Map<String, Object?> toJson() => {
    'noteId': noteId,
    if (chunkId != null) 'chunkId': chunkId,
    'title': title,
    'snippet': snippet,
    'score': score,
    'source': source,
  };

  factory Citation.fromJson(Map<String, Object?> json) => Citation(
    noteId: (json['noteId'] ?? '').toString(),
    chunkId: json['chunkId'] as String?,
    title: (json['title'] ?? '').toString(),
    snippet: (json['snippet'] ?? '').toString(),
    score: Json.asDouble(json['score']) ?? 0,
    source: (json['source'] ?? 'note').toString(),
  );
}
