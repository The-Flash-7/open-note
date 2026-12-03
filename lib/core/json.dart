// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:convert';

/// Defensive JSON accessors. Provider payloads and tool arguments are
/// untrusted input; never cast blindly.
class Json {
  Json._();

  static Map<String, dynamic> asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return value.map((k, v) => MapEntry(k.toString(), v));
    return const {};
  }

  static List<dynamic> asList(Object? value) =>
      value is List ? value : const [];

  static String? asString(Object? value) => switch (value) {
    null => null,
    String s => s,
    _ => value.toString(),
  };

  static double? asDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  static int? asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static bool asBool(Object? value, {bool fallback = false}) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final normalized = value.toLowerCase();
      if (normalized == 'true' || normalized == '1') return true;
      if (normalized == 'false' || normalized == '0') return false;
    }
    return fallback;
  }

  static String? tryString(Object? value) => value is String ? value : null;

  static String encode(Object? value) {
    try {
      return jsonEncode(value);
    } catch (_) {
      return '{}';
    }
  }

  static Map<String, dynamic> decodeMap(String? source) {
    if (source == null || source.trim().isEmpty) return const {};
    try {
      return asMap(jsonDecode(source));
    } catch (_) {
      return const {};
    }
  }

  static List<dynamic> decodeList(String? source) {
    if (source == null || source.trim().isEmpty) return const [];
    try {
      return asList(jsonDecode(source));
    } catch (_) {
      return const [];
    }
  }

  static Map<String, dynamic> deepMerge(
    Map<String, dynamic> base,
    Map<String, dynamic> overrides,
  ) {
    final result = Map<String, dynamic>.from(base);
    for (final entry in overrides.entries) {
      final current = result[entry.key];
      final next = entry.value;
      if (current is Map<String, dynamic> && next is Map<String, dynamic>) {
        result[entry.key] = deepMerge(current, next);
      } else {
        result[entry.key] = next;
      }
    }
    return result;
  }

  static Map<String, dynamic> withoutNulls(Map<String, dynamic> source) =>
      source.entries
          .where((e) => e.value != null)
          .fold<Map<String, dynamic>>({}, (acc, e) => acc..[e.key] = e.value);

  /// Parses a JSON object returned by a model. This is only used for the rare
  /// fallback path; the harness itself relies on native tool calls.
  static Map<String, dynamic>? looseObject(String source) {
    var text = source.trim();
    if (text.isEmpty) return null;
    if (text.startsWith('```')) {
      text = text.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
      final end = text.lastIndexOf('```');
      if (end >= 0) text = text.substring(0, end);
    }
    try {
      final value = jsonDecode(text);
      return value is Map ? asMap(value) : null;
    } catch (_) {
      final start = text.indexOf('{');
      final end = text.lastIndexOf('}');
      if (start >= 0 && end > start) {
        try {
          return asMap(jsonDecode(text.substring(start, end + 1)));
        } catch (_) {
          return null;
        }
      }
      return null;
    }
  }
}
