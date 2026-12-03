// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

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
  Timer? _speechTicker;

  static const _coloredIconAsset = 'assets/images/tray/tray_icon.png';
  static const _recordingIconAsset = 'assets/images/tray/tray_recording.png';

  Future<void> init() async {
    if (!PlatformInfo.detect().isDesktop) return;
    try {
      trayManager.addListener(this);
      await _applyIcon(recording: false);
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

  Future<void> _applyIcon({required bool recording}) async {
    if (Platform.isMacOS) {
      await trayManager.setIcon(
        recording ? _recordingIconAsset : _coloredIconAsset,
        isTemplate: false,
        iconSize: 19,
      );
      return;
    }
    final path = await _materializeAsset(
      recording ? _recordingIconAsset : _coloredIconAsset,
    );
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
      MenuItem(key: 'media', label: '音视频转笔记'),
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
    if (wasActive != _recordingActive) {
      _applyIcon(
        recording: _recordingActive || _speechActive,
      ).catchError((_) {});
      unawaited(_rebuildMenu());
    }
    _refreshIndicators();
  }

  void updateSpeech(LiveSpeechController controller) {
    if (!_initialized) return;
    final wasActive = _speechActive;
    _speechActive = controller.isActive;
    if (wasActive != _speechActive) {
      _applyIcon(
        recording: _recordingActive || _speechActive,
      ).catchError((_) {});
      _speechTicker?.cancel();
      if (_speechActive) {
        _speechTicker = Timer.periodic(const Duration(seconds: 1), (_) {
          _refreshIndicators();
        });
      } else {
        _speechTicker = null;
      }
    }
    _refreshIndicators();
  }

  void _refreshIndicators() {
    if (!_initialized) return;
    final recording = features.recording;
    final speech = features.speech;
    String title = '';
    String tooltip = 'OpenNote';
    if (recording.isActive) {
      final paused = recording.phase == RecordingPhase.paused;
      title = '${paused ? '❚❚' : '●'} ${_formatDuration(recording.elapsed)}';
      tooltip =
          '${paused ? '录音已暂停' : '录音中'} ${_formatDuration(recording.elapsed)} · OpenNote';
    } else if (speech.isActive) {
      title = '◌ ${_formatDuration(speech.elapsed)}';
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

  @override
  void onTrayIconMouseDown() {
    // The menu is about to open; warm the panel engine while the user reads it.
    unawaited(features.prepare());
    // Windows shows the menu on mouse-down. macOS waits for mouse-up: opening
    // it on mouse-down lets the following mouse-up dismiss it immediately.
    if (Platform.isWindows) {
      trayManager.popUpContextMenu().catchError((_) {});
    }
  }

  @override
  void onTrayIconMouseUp() {
    unawaited(features.prepare());
    if (Platform.isMacOS) {
      trayManager.popUpContextMenu().catchError((_) {});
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
    // Let the native menu close before opening another window.
    Timer.run(() => _handle(key));
  }

  Future<void> dispose() async {
    _speechTicker?.cancel();
    if (!_initialized) return;
    trayManager.removeListener(this);
    try {
      await trayManager.destroy();
    } catch (_) {}
    _initialized = false;
  }
}
