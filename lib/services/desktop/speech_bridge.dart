// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/services.dart';

/// Thin bridge to the macOS Speech framework. Windows and Linux ignore every
/// call because the tray hides this feature there.
class SpeechBridge {
  static const MethodChannel _channel = MethodChannel(
    'net.zsdn.opennote/speech',
  );

  Future<Map<String, Object?>?> start({String locale = 'zh-CN'}) async {
    try {
      final result = await _channel.invokeMethod<Map<Object?, Object?>>(
        'startSpeech',
        {'locale': locale},
      );
      return result?.map((key, value) => MapEntry(key.toString(), value));
    } on MissingPluginException {
      return null;
    }
  }

  Future<Map<String, Object?>?> poll() async {
    try {
      final result = await _channel.invokeMethod<Map<Object?, Object?>>(
        'pollSpeech',
      );
      return result?.map((key, value) => MapEntry(key.toString(), value));
    } on MissingPluginException {
      return null;
    }
  }

  Future<Map<String, Object?>?> stop() async {
    try {
      final result = await _channel.invokeMethod<Map<Object?, Object?>>(
        'stopSpeech',
      );
      return result?.map((key, value) => MapEntry(key.toString(), value));
    } on MissingPluginException {
      return null;
    }
  }
}
