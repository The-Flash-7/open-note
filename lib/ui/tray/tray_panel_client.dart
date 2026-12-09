// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/logger.dart';

/// RPC client used by the secondary panel window. It never touches the
/// database directly; every action is forwarded to the main engine.
class TrayPanelClient {
  final ValueNotifier<Map<String, Object?>> state = ValueNotifier({});
  final ValueNotifier<String?> toast = ValueNotifier(null);
  final ValueNotifier<bool> connected = ValueNotifier(false);

  static const _bridge = WindowMethodChannel(
    'opennote.tray.bridge',
    mode: ChannelMode.unidirectional,
  );
  static const _events = WindowMethodChannel(
    'opennote.tray.events',
    mode: ChannelMode.unidirectional,
  );

  Future<void> init() async {
    try {
      await _events.setMethodCallHandler(_handleEvent);
    } catch (error, stack) {
      // Re-creating the panel window in the same engine used to throw
      // CHANNEL_LIMIT_REACHED here and surface as an uncaught zone error. Keep
      // the panel usable and record why event delivery may be degraded.
      AppLogger.instance.warn(
        'tray',
        'Tray panel event channel already bound',
        error: error,
        stackTrace: stack,
      );
    }
    await _ready();
  }

  Future<void> _ready() async {
    for (var attempt = 0; attempt < 20; attempt++) {
      try {
        final result = await _bridge.invokeMethod<Map<Object?, Object?>>(
          'ready',
        );
        connected.value = true;
        if (result != null) {
          state.value = result.map(
            (key, value) => MapEntry(key.toString(), value),
          );
        }
        return;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    }
  }

  Future<Map<String, Object?>> call(
    String method, [
    Map<String, Object?> arguments = const {},
  ]) async {
    try {
      final result = await _bridge.invokeMethod<Map<Object?, Object?>>(
        method,
        arguments,
      );
      final mapped =
          result?.map((key, value) => MapEntry(key.toString(), value)) ??
          const <String, Object?>{};
      // Every recording/speech action returns the current snapshot. Applying
      // it here makes the panel responsive even if a later push event is lost.
      if (_looksLikeSnapshot(mapped)) applySnapshot(mapped);
      return mapped;
    } catch (error) {
      return {'ok': false, 'error': '$error'};
    }
  }

  void applySnapshot(Object? raw) {
    if (raw is! Map) return;
    state.value = raw.map((key, value) => MapEntry(key.toString(), value));
  }

  void applyEvent(String? type, Object? data) {
    if (type == 'snapshot') {
      applySnapshot(data);
    } else if (type == 'toast' && data is Map) {
      toast.value = data['message']?.toString();
    }
  }

  bool _looksLikeSnapshot(Map<String, Object?> value) {
    return value.containsKey('recording') ||
        value.containsKey('speech') ||
        value.containsKey('media');
  }

  Future<Object?> _handleEvent(MethodCall call) async {
    if (call.method != 'event') return null;
    final raw = call.arguments;
    if (raw is! Map) return null;
    applyEvent(raw['type']?.toString(), raw['data']);
    return null;
  }

  void dispose() {
    state.dispose();
    toast.dispose();
    connected.dispose();
  }
}
