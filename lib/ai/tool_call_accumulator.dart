// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:convert';

import '../domain/tool_call.dart';
import 'models.dart';

/// Reassembles streamed tool-call deltas. Providers send id/name once and the
/// JSON arguments in fragments; some send multiple calls interleaved by index.
class ToolCallAccumulator {
  final Map<int, _PartialToolCall> _calls = {};

  bool get isEmpty => _calls.isEmpty;
  int get length => _calls.length;

  void add(AiToolCallDelta delta) {
    final partial = _calls.putIfAbsent(delta.index, _PartialToolCall.new);
    if (delta.id != null && delta.id!.isNotEmpty) partial.id = delta.id;
    if (delta.name != null && delta.name!.isNotEmpty) partial.name = delta.name;
    if (delta.argumentsDelta.isNotEmpty) {
      partial.arguments.write(delta.argumentsDelta);
    }
  }

  List<ToolCall> build() {
    final indices = _calls.keys.toList()..sort();
    return indices
        .map((index) {
          final partial = _calls[index]!;
          final name = partial.name?.trim() ?? '';
          var arguments = partial.arguments.toString().trim();
          if (arguments.isEmpty) arguments = '{}';
          // Defensive repair for the rare provider that emits malformed JSON.
          if (!_looksLikeJsonObject(arguments)) {
            arguments = '{}';
          }
          return ToolCall(
            id: partial.id?.isNotEmpty == true
                ? partial.id!
                : 'call_${index}_${DateTime.now().microsecondsSinceEpoch}',
            name: name,
            argumentsJson: arguments,
          );
        })
        .where((call) => call.name.isNotEmpty)
        .toList();
  }

  void clear() => _calls.clear();

  static bool _looksLikeJsonObject(String value) {
    final trimmed = value.trim();
    if (!trimmed.startsWith('{')) return false;
    try {
      jsonDecode(trimmed);
      return true;
    } catch (_) {
      return false;
    }
  }
}

class _PartialToolCall {
  String? id;
  String? name;
  final StringBuffer arguments = StringBuffer();
}
