// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:tray_manager/tray_manager.dart';

import '../../app/app_commands.dart';
import '../../app/app_services.dart';
import '../../core/logger.dart';
import '../../core/platform_info.dart';
import 'live_speech_controller.dart';
import 'panel_protocol.dart';
import 'recording_controller.dart';
import 'tray_feature_controller.dart';

enum _TrayActivity { idle, recording, realtime }

/// Owns the menu-bar/status-area icon and its quick actions.
class TrayService with TrayListener {
  TrayService({
    required this.services,
    required this.features,
    required this.onShowMain,
    required this.onQuit,
  });

  final AppServices services;
  final TrayFeatureController features;
  final VoidCallback onShowMain;
  final Future<void> Function() onQuit;

  bool _initialized = false;
  bool _quitting = false;
  bool _recordingActive = false;
  bool _speechActive = false;
  bool _dotVisible = true;
  Timer? _indicatorTicker;
  _TrayActivity _iconActivity = _TrayActivity.idle;
  bool _iconDot = false;

  static const _coloredIconAsset = 'assets/images/tray/tray_icon.png';
  static const _recordingIconAsset = 'assets/images/tray/tray_recording.png';
  static const _recordingActiveIconAsset =
      'assets/images/tray/tray_recording_active.png';
  static const _realtimeIconAsset = 'assets/images/tray/tray_realtime.png';
  static const _realtimeActiveIconAsset =
      'assets/images/tray/tray_realtime_active.png';
  // Menu bar art has to follow the system appearance. A colored icon with a
  // white background disappears on a light menu bar, so macOS gets template
  // images (alpha mask, drawn black or white by the system).
  static const _templateIconAsset =
      'assets/images/tray/tray_icon_template.png';
  static const _templateRecordingIconAsset =
      'assets/images/tray/tray_recording_template.png';
  static const _templateRecordingActiveIconAsset =
      'assets/images/tray/tray_recording_active_template.png';
  static const _templateRealtimeIconAsset =
      'assets/images/tray/tray_realtime_template.png';
  static const _templateRealtimeActiveIconAsset =
      'assets/images/tray/tray_realtime_active_template.png';
  // Windows' LoadImage only understands .ico. Passing a PNG here leaves
  // NOTIFYICONDATA with a null HICON, so the process runs but no icon shows.
  static const _windowsIconAsset = 'assets/images/tray/tray_icon.ico';
  static const _windowsRecordingIconAsset =
      'assets/images/tray/tray_recording.ico';
  static const _windowsRecordingActiveIconAsset =
      'assets/images/tray/tray_recording_active.ico';
  static const _windowsRealtimeIconAsset =
      'assets/images/tray/tray_realtime.ico';
  static const _windowsRealtimeActiveIconAsset =
      'assets/images/tray/tray_realtime_active.ico';

  Future<void> init() async {
    if (!PlatformInfo.detect().isDesktop) return;
    try {
      trayManager.addListener(this);
      await _applyIcon(_TrayActivity.idle, showDot: false);
      await trayManager.setToolTip('OpenNote');
      await _rebuildMenu();
      _initialized = true;
    } catch (error, stack) {
      AppLogger.instance.warn(
        'tray',
        'System tray is unavailable',
        error: error,
        stackTrace: stack,
      );
    }
  }

  Future<void> _applyIcon(
    _TrayActivity activity, {
    required bool showDot,
  }) async {
    final macAsset = switch (activity) {
      _TrayActivity.idle => _coloredIconAsset,
      _TrayActivity.recording =>
        showDot ? _recordingActiveIconAsset : _recordingIconAsset,
      _TrayActivity.realtime =>
        showDot ? _realtimeActiveIconAsset : _realtimeIconAsset,
    };
    if (Platform.isMacOS) {
      final template = switch (activity) {
        _TrayActivity.idle => _templateIconAsset,
        _TrayActivity.recording =>
          showDot
              ? _templateRecordingActiveIconAsset
              : _templateRecordingIconAsset,
        _TrayActivity.realtime =>
          showDot ? _templateRealtimeActiveIconAsset : _templateRealtimeIconAsset,
      };
      await trayManager.setIcon(template, isTemplate: true, iconSize: 19);
      return;
    }
    final asset = Platform.isWindows
        ? switch (activity) {
            _TrayActivity.idle => _windowsIconAsset,
            _TrayActivity.recording =>
              showDot
                  ? _windowsRecordingActiveIconAsset
                  : _windowsRecordingIconAsset,
            _TrayActivity.realtime =>
              showDot
                  ? _windowsRealtimeActiveIconAsset
                  : _windowsRealtimeIconAsset,
          }
        : macAsset;
    final path = await _materializeAsset(asset);
    await trayManager.setIcon(path, iconSize: 18);
  }

  Future<String> _materializeAsset(String asset) async {
    final directory = Directory(
      p.join(services.database.rootDirectory.path, 'tray'),
    );
    await directory.create(recursive: true);
    final file = File(p.join(directory.path, p.basename(asset)));
    if (!await file.exists()) {
      final data = await rootBundle.load(asset);
      await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
    }
    return file.path;
  }

  Future<void> _rebuildMenu() async {
    final items = <MenuItem>[
      MenuItem(key: 'show', label: '打开 OpenNote'),
      MenuItem.separator(),
      MenuItem(key: 'quick', label: '随手记'),
      // Windows and Linux open quick actions inside the main window, where the
      // 音视频转笔记 button already lives; a duplicate tray entry only adds a
      // second path to the same dialog. macOS keeps the popover entry.
      if (Platform.isMacOS) MenuItem(key: 'media', label: '音视频转笔记'),
      MenuItem(key: 'recording', label: '录音转笔记'),
      if (Platform.isMacOS) MenuItem(key: 'realtime', label: '实时转录笔记（macOS）'),
      MenuItem.separator(),
      MenuItem(key: 'cici', label: 'Cici Agent'),
      MenuItem.separator(),
      MenuItem(key: 'quit', label: '退出 OpenNote'),
    ];
    await trayManager.setContextMenu(Menu(items: items));
  }

  Future<void> _open(TrayPanelMode mode) async {
    try {
      Rect? anchor;
      try {
        anchor = await trayManager.getBounds();
      } catch (_) {
        // Linux status notifiers do not expose their bounds. The panel then
        // falls back to the centre of the screen.
      }
      await features.open(mode, anchor: anchor);
    } catch (error, stack) {
      AppLogger.instance.warn(
        'tray',
        'Failed to open ${mode.name} panel',
        error: error,
        stackTrace: stack,
      );
      await services.system.notify(
        title: '无法打开浮动窗口',
        body: '请稍后重试，或从主界面使用该功能。',
      );
    }
  }

  Future<void> _handle(String? key) async {
    if (key == null || _quitting) return;
    switch (key) {
      case 'show':
        await features.closePanel();
        onShowMain();
        return;
      case 'quick':
        await _open(TrayPanelMode.quickCapture);
        return;
      case 'media':
        await _open(TrayPanelMode.mediaImport);
        return;
      case 'recording':
        await _open(TrayPanelMode.recording);
        return;
      case 'realtime':
        if (Platform.isMacOS) {
          await _open(TrayPanelMode.realtime);
        }
        return;
      case 'cici':
        await features.closePanel();
        onShowMain();
        services.commands.emit(AppCommand.openCici);
        return;
      case 'quit':
        await quit();
        return;
    }
  }

  Future<void> quit() async {
    if (_quitting) return;
    _quitting = true;
    try {
      await features.shutdown();
      features.dispose();
      await trayManager.destroy();
    } catch (error) {
      AppLogger.instance.warn(
        'tray',
        'Failed to shut down tray features',
        error: error,
      );
    }
    await onQuit();
  }

  void updateRecording(RecordingController controller) {
    if (!_initialized) return;
    final wasActive = _recordingActive;
    _recordingActive = controller.isActive;
    _syncIndicatorTicker();
    if (wasActive != _recordingActive) unawaited(_rebuildMenu());
    _refreshIndicators();
  }

  void updateSpeech(LiveSpeechController controller) {
    if (!_initialized) return;
    final wasActive = _speechActive;
    _speechActive = controller.isActive;
    _syncIndicatorTicker();
    if (wasActive != _speechActive) unawaited(_rebuildMenu());
    _refreshIndicators();
  }

  /// One pulse drives both capture modes, so the red dot behaves identically
  /// whether the user is recording or live-transcribing. A paused recording
  /// keeps the pause glyph steady instead of pulsing.
  void _syncIndicatorTicker() {
    final blinking =
        (_recordingActive &&
            features.recording.phase != RecordingPhase.paused) ||
        _speechActive;
    if (!blinking) {
      _indicatorTicker?.cancel();
      _indicatorTicker = null;
      _dotVisible = true;
      return;
    }
    _indicatorTicker ??= Timer.periodic(const Duration(milliseconds: 600), (_) {
      _dotVisible = !_dotVisible;
      _refreshIndicators();
    });
  }

  void _refreshIndicators() {
    if (!_initialized) return;
    final recording = features.recording;
    final speech = features.speech;
    final activity = recording.isActive
        ? _TrayActivity.recording
        : speech.isActive
        ? _TrayActivity.realtime
        : _TrayActivity.idle;
    final paused =
        recording.isActive && recording.phase == RecordingPhase.paused;
    final showDot = activity != _TrayActivity.idle && !paused && _dotVisible;
    if (activity != _iconActivity || showDot != _iconDot) {
      _iconActivity = activity;
      _iconDot = showDot;
      unawaited(_applyIcon(activity, showDot: showDot).catchError((_) {}));
    }

    String title = '';
    String tooltip = 'OpenNote';
    if (recording.isActive) {
      title = '${paused ? '❚❚ ' : ''}${_formatDuration(recording.elapsed)}';
      tooltip =
          '${paused ? '录音已暂停' : '录音中'} ${_formatDuration(recording.elapsed)} · OpenNote';
    } else if (speech.isActive) {
      title = _formatDuration(speech.elapsed);
      tooltip = '实时转录中 ${_formatDuration(speech.elapsed)} · OpenNote';
    }
    unawaited(trayManager.setTitle(title).catchError((_) {}));
    unawaited(trayManager.setToolTip(tooltip).catchError((_) {}));
  }

  String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes.toString().padLeft(2, '0');
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    final hours = duration.inHours;
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  /// While a capture is running, a plain click jumps straight back to that
  /// feature's popover. Right-click still opens the menu, so other actions are
  /// never more than one right-click away.
  Future<void> _openActiveCaptureOrMenu() async {
    final active = features.activeCaptureMode;
    if (active != null) {
      await _open(active);
      return;
    }
    try {
      await trayManager.popUpContextMenu();
    } catch (_) {}
  }

  @override
  void onTrayIconMouseDown() {
    unawaited(features.prepare());
    // Windows opens its menu on mouse-down. macOS waits for mouse-up: opening
    // it on mouse-down lets the following mouse-up dismiss it immediately.
    if (Platform.isWindows) {
      unawaited(_openActiveCaptureOrMenu());
    }
  }

  @override
  void onTrayIconMouseUp() {
    unawaited(features.prepare());
    if (Platform.isMacOS) {
      unawaited(_openActiveCaptureOrMenu());
    }
  }

  @override
  void onTrayIconRightMouseDown() {
    if (!Platform.isLinux) {
      trayManager.popUpContextMenu().catchError((_) {});
    }
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    final key = menuItem.key;
    // Let the native menu finish closing before opening another window. A
    // Timer.run() only waits one event-loop turn; the menu can still own the
    // foreground when the panel calls SetForegroundWindow, which leaves the
    // panel visible but unable to receive keyboard input.
    unawaited(
      Future<void>.delayed(
        const Duration(milliseconds: 120),
        () => _handle(key),
      ),
    );
  }

  Future<void> dispose() async {
    _indicatorTicker?.cancel();
    if (!_initialized) return;
    trayManager.removeListener(this);
    try {
      await trayManager.destroy();
    } catch (_) {}
    _initialized = false;
  }
}
