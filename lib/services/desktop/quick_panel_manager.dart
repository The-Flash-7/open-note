// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:convert';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/services.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:tray_manager/tray_manager.dart';

import '../../core/logger.dart';
import '../../core/platform_info.dart';
import 'panel_protocol.dart';

typedef PanelCallHandler =
    Future<Object?> Function(String method, Map<String, Object?> arguments);

/// Creates and reuses the small tray window. The window has its own Flutter
/// engine, so it is deliberately a thin remote control: all database, media and
/// recording work stays in the main engine behind [onCall].
class QuickPanelManager {
  QuickPanelManager({required this.onCall});

  final PanelCallHandler onCall;

  WindowController? _controller;
  Future<void>? _creating;
  Completer<void>? _ready;
  TrayPanelMode? _mode;
  String _locale = 'zh';
  String _theme = 'system';
  Rect? _anchor;
  Rect? _lastTrackedAnchor;
  Timer? _anchorTimer;
  bool _panelVisible = false;

  static const _bridge = WindowMethodChannel(
    'opennote.tray.bridge',
    mode: ChannelMode.unidirectional,
  );
  static const _events = WindowMethodChannel(
    'opennote.tray.events',
    mode: ChannelMode.unidirectional,
  );

  /// Implemented by the Windows runner. Activating the panel has to happen on
  /// the platform thread that created it, where SetActiveWindow is allowed.
  static const _window = MethodChannel('opennote.window');

  Future<void> init() async {
    if (!PlatformInfo.detect().isDesktop) return;
    await _bridge.setMethodCallHandler(_handleCall);
  }

  Future<Object?> _handleCall(MethodCall call) async {
    if (call.method == 'ready') {
      final completer = _ready;
      if (completer != null && !completer.isCompleted) completer.complete();
      return onCall('snapshot', const {});
    }
    if (call.method == 'panel.visibility') {
      final raw = call.arguments;
      _setPanelVisible(raw is Map && raw['visible'] == true);
      return {'ok': true};
    }
    if (call.method == 'panel.activate') {
      final raw = call.arguments;
      final handle = raw is Map ? (raw['handle'] as num?)?.toInt() : null;
      if (handle != null) {
        try {
          await _window.invokeMethod<bool>('activate', {'handle': handle});
        } catch (_) {
          // Only the Windows runner implements this channel.
        }
      }
      return {'ok': true};
    }
    final raw = call.arguments;
    final arguments = raw is Map
        ? raw.map((key, value) => MapEntry(key.toString(), value))
        : <String, Object?>{};
    return onCall(call.method, arguments);
  }

  Future<void> open(
    TrayPanelMode mode, {
    required String locale,
    required String theme,
    Rect? anchor,
  }) async {
    _mode = mode;
    _locale = locale;
    _theme = theme;
    _anchor = anchor;
    try {
      if (_controller == null) {
        await _ensureCreated(mode);
      }
      await _sendOpen(mode);
    } catch (error, stack) {
      AppLogger.instance.warn(
        'tray',
        'Failed to open tray panel',
        error: error,
        stackTrace: stack,
      );
      _controller = null;
      _ready = null;
      try {
        await _ensureCreated(mode);
        await _sendOpen(mode);
      } catch (retryError) {
        AppLogger.instance.warn(
          'tray',
          'Tray panel retry failed',
          error: retryError,
        );
      }
    }
  }

  /// Starts the secondary engine before the user picks a menu item. This is
  /// deliberately idempotent: a menu click that races the prewarm awaits the
  /// same creation future instead of creating a second window.
  Future<void> prepare({required String locale, required String theme}) async {
    if (!PlatformInfo.detect().isDesktop || _controller != null) return;
    _locale = locale;
    _theme = theme;
    try {
      await _ensureCreated(TrayPanelMode.quickCapture);
    } catch (error, stack) {
      AppLogger.instance.warn(
        'tray',
        'Failed to prewarm tray panel',
        error: error,
        stackTrace: stack,
      );
    }
  }

  Future<void> _ensureCreated(TrayPanelMode mode) {
    if (_controller != null) return Future<void>.value();
    return _creating ??= _create(mode).whenComplete(() {
      _creating = null;
    });
  }

  Future<void> _create(TrayPanelMode mode) async {
    _ready = Completer<void>();
    final arguments = jsonEncode({
      'kind': 'opennote.tray-panel',
      'mode': mode.name,
      'locale': _locale,
      'theme': _theme,
      'macos': PlatformInfo.detect().kind == PlatformKind.macos,
    });
    final controller = await WindowController.create(
      WindowConfiguration(arguments: arguments, hiddenAtLaunch: true),
    );
    _controller = controller;
    try {
      await _ready!.future.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      // The window may still be loading; _sendOpen retries below.
    }
  }

  /// Linux status notifiers do not expose their icon bounds. Put the panel in
  /// the bottom-right corner of the primary display instead of the middle of
  /// the screen, which is where a floating utility window belongs on Linux.
  Future<Offset?> _fallbackPosition(TrayPanelMode mode) async {
    try {
      final display = await screenRetriever.getPrimaryDisplay();
      final origin = display.visiblePosition ?? Offset.zero;
      final extent = display.visibleSize ?? display.size;
      final frame = Rect.fromLTWH(
        origin.dx,
        origin.dy,
        extent.width,
        extent.height,
      );
      final anchor = Rect.fromLTWH(frame.right - 48, frame.bottom - 24, 24, 24);
      return trayPanelPositionFor(
        mode: mode,
        anchor: anchor,
        visibleFrame: frame,
        showCaret: false,
        preferAbove: true,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _sendOpen(TrayPanelMode mode) async {
    final controller = _controller;
    if (controller == null) return;
    final anchor = _anchor;
    final isMacOS = PlatformInfo.detect().kind == PlatformKind.macos;
    var position = anchor == null
        ? null
        : trayPanelPositionFor(
            mode: mode,
            anchor: anchor,
            showCaret: isMacOS,
            preferAbove: !isMacOS,
          );
    if (position == null && !isMacOS) {
      position = await _fallbackPosition(mode);
    }
    final payload = <String, Object?>{
      'mode': mode.name,
      'locale': _locale,
      'theme': _theme,
      if (position != null) 'position': {'x': position.dx, 'y': position.dy},
    };
    Object? lastError;
    for (var attempt = 0; attempt < 8; attempt++) {
      try {
        await controller.invokeMethod('open', payload);
        _setPanelVisible(true);
        return;
      } catch (error) {
        lastError = error;
        await Future<void>.delayed(const Duration(milliseconds: 180));
      }
    }
    throw StateError('浮窗没有响应：$lastError');
  }

  void _setPanelVisible(bool visible) {
    _panelVisible = visible;
    if (!visible) {
      _stopAnchorTracking();
      return;
    }
    _startAnchorTracking();
  }

  /// Menu-bar icons shift sideways whenever another app adds or removes one.
  /// While the popover is open, track the status item so the caret keeps
  /// pointing at OpenNote instead of staying where the icon used to be.
  void _startAnchorTracking() {
    _stopAnchorTracking();
    if (PlatformInfo.detect().kind != PlatformKind.macos ||
        _controller == null) {
      return;
    }
    _lastTrackedAnchor = _anchor;
    _anchorTimer = Timer.periodic(const Duration(milliseconds: 350), (_) {
      unawaited(_refreshTrackedAnchor());
    });
  }

  void _stopAnchorTracking() {
    _anchorTimer?.cancel();
    _anchorTimer = null;
    _lastTrackedAnchor = null;
  }

  Future<void> _refreshTrackedAnchor() async {
    if (!_panelVisible || _controller == null) {
      _stopAnchorTracking();
      return;
    }
    Rect? bounds;
    try {
      bounds = await trayManager.getBounds();
    } catch (_) {
      return;
    }
    if (bounds == null) return;
    final previous = _lastTrackedAnchor;
    final moved =
        previous == null ||
        (bounds.center - previous.center).distance > 1 ||
        (bounds.width - previous.width).abs() > 1;
    if (!moved) return;
    _lastTrackedAnchor = bounds;
    _anchor = bounds;
    final mode = _mode;
    final controller = _controller;
    if (mode == null || controller == null) return;
    final position = trayPanelPositionFor(
      mode: mode,
      anchor: bounds,
      showCaret: true,
    );
    try {
      await controller.invokeMethod('position', {
        'x': position.dx,
        'y': position.dy,
      });
    } catch (_) {
      // The panel may be closing; the next open sends a fresh position.
    }
  }

  Future<void> sendEvent(String type, Map<String, Object?> data) async {
    final controller = _controller;
    if (controller != null) {
      try {
        // The window controller is the same reliable RPC used by open/close.
        // Prefer it over the separate event channel for live state.
        await controller.invokeMethod('event', {'type': type, 'data': data});
        return;
      } catch (_) {
        // Fall through to the event channel while the panel is still booting.
      }
    }
    try {
      await _events.invokeMethod('event', {'type': type, 'data': data});
    } catch (_) {
      // The panel may not be open, which is the normal case for background
      // transcription and recording notifications.
    }
  }

  Future<void> close() async {
    final controller = _controller;
    _controller = null;
    _ready = null;
    _mode = null;
    _anchor = null;
    _panelVisible = false;
    _stopAnchorTracking();
    if (controller == null) return;
    try {
      await controller.invokeMethod('close');
    } catch (_) {}
  }

  TrayPanelMode? get mode => _mode;
}
