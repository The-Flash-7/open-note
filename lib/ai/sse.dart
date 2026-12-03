// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:async';
import 'dart:convert';

class SseEvent {
  const SseEvent({this.event, required this.data});
  final String? event;
  final String data;
}

/// Minimal Server-Sent Events parser. Handles multi-line data, comments,
/// CRLF, chunk boundaries and the optional `event:` field.
class SseParser {
  SseParser._();

  static Stream<SseEvent> parse(Stream<List<int>> bytes) async* {
    String? event;
    final data = StringBuffer();
    var hasData = false;

    await for (final line
        in bytes
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
      if (line.isEmpty) {
        if (hasData) {
          yield SseEvent(event: event, data: data.toString());
          data.clear();
          hasData = false;
          event = null;
        }
        continue;
      }
      if (line.startsWith(':')) continue;
      if (line.startsWith('event:')) {
        event = line.substring(6).trim();
        continue;
      }
      if (line.startsWith('data:')) {
        var value = line.substring(5);
        if (value.startsWith(' ')) value = value.substring(1);
        if (hasData) data.write('\n');
        data.write(value);
        hasData = true;
      }
    }

    if (hasData) {
      yield SseEvent(event: event, data: data.toString());
    }
  }
}

class SseError implements Exception {
  SseError(this.message);
  final String message;
  @override
  String toString() => 'SseError: $message';
}
