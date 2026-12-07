// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:record/record.dart';

import '../../core/logger.dart';
import '../../domain/transcription_language.dart';
import 'recording_errors.dart';

enum RecordingPhase {
  idle,
  starting,
  recording,
  paused,
  stopping,
  processing,
  error,
}

/// Owns the microphone recorder. It lives in the main window's engine because
/// that is where the tray, notifications and media pipeline already live; the
/// small floating panel is only a remote control.
class RecordingController extends ChangeNotifier {
  RecordingController({required this.rootDirectory, required this.onStopped});

  final Directory rootDirectory;
  final Future<void> Function(String path, String title) onStopped;

  AudioRecorder? _recorder;
  Timer? _ticker;
  Stopwatch _stopwatch = Stopwatch();
  RecordingPhase _phase = RecordingPhase.idle;
  String? _error;
  String? _filePath;
  String? _encoderExtension;
  DateTime? _startedAt;
  Duration _elapsed = Duration.zero;
  String _language = defaultTranscriptionLanguage;

  RecordingPhase get phase => _phase;
  String? get error => _error;
  String? get filePath => _filePath;
  DateTime? get startedAt => _startedAt;
  Duration get elapsed => _elapsed;

  /// Language selected when this recording started, used for the automatic
  /// transcription after stop.
  String get language => _language;
  bool get isActive =>
      _phase == RecordingPhase.recording || _phase == RecordingPhase.paused;
  bool get isBusy =>
      _phase == RecordingPhase.starting ||
      _phase == RecordingPhase.stopping ||
      _phase == RecordingPhase.processing;

  String get statusLabel => switch (_phase) {
    RecordingPhase.idle => '未录音',
    RecordingPhase.starting => '正在启动麦克风…',
    RecordingPhase.recording => '录音中',
    RecordingPhase.paused => '已暂停',
    RecordingPhase.stopping => '正在保存录音…',
    RecordingPhase.processing => '正在转写…',
    RecordingPhase.error => '录音失败',
  };

  /// Clears a previous failure when the panel is reopened.
  ///
  /// The panel is hidden, not destroyed, so its state (and the error from a
  /// missing microphone) used to survive closing and reopening it. Only a
  /// finished session is reset; an active, starting or processing recording is
  /// left untouched.
  void resetIfIdle() {
    if (_phase != RecordingPhase.idle && _phase != RecordingPhase.error) {
      return;
    }
    if (_phase == RecordingPhase.idle &&
        _error == null &&
        _elapsed == Duration.zero &&
        _filePath == null) {
      return;
    }
    _phase = RecordingPhase.idle;
    _error = null;
    _filePath = null;
    _startedAt = null;
    _elapsed = Duration.zero;
    notifyListeners();
  }

  Future<void> start({String? language}) async {
    if (_phase != RecordingPhase.idle && _phase != RecordingPhase.error) return;
    _language = normalizeTranscriptionLanguage(language);
    _phase = RecordingPhase.starting;
    _error = null;
    _elapsed = Duration.zero;
    _startedAt = null;
    notifyListeners();
    try {
      final recorder = _recorder ??= AudioRecorder();
      final allowed = await recorder.hasPermission();
      if (!allowed) {
        _fail(
          '没有麦克风权限。请在「系统设置 › 隐私与安全性 › 麦克风」中'
          '允许 OpenNote 后重试。',
        );
        return;
      }

      var encoder = AudioEncoder.aacLc;
      var extension = 'm4a';
      try {
        if (!await recorder.isEncoderSupported(encoder)) {
          encoder = AudioEncoder.wav;
          extension = 'wav';
        }
      } catch (_) {
        encoder = AudioEncoder.wav;
        extension = 'wav';
      }

      final directory = Directory(p.join(rootDirectory.path, 'recordings'));
      await directory.create(recursive: true);
      final stamp = DateTime.now();
      String two(int value) => value.toString().padLeft(2, '0');
      final name =
          'recording-${stamp.year}${two(stamp.month)}${two(stamp.day)}-'
          '${two(stamp.hour)}${two(stamp.minute)}${two(stamp.second)}';
      _filePath = p.join(directory.path, '$name.$extension');
      _encoderExtension = extension;
      await recorder.start(
        RecordConfig(
          encoder: encoder,
          bitRate: 64000,
          sampleRate: 16000,
          numChannels: 1,
          autoGain: true,
          echoCancel: false,
          noiseSuppress: true,
        ),
        path: _filePath!,
      );
      _startedAt = DateTime.now();
      _stopwatch = Stopwatch()..start();
      _elapsed = Duration.zero;
      _phase = RecordingPhase.recording;
      _ticker?.cancel();
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (_phase != RecordingPhase.recording) return;
        _elapsed = _stopwatch.elapsed;
        notifyListeners();
      });
      notifyListeners();
    } catch (error, stack) {
      AppLogger.instance.warn(
        'recording',
        'Failed to start microphone',
        error: error,
        stackTrace: stack,
      );
      _fail(
        friendlyRecordingError(
          error,
          fallback:
              '无法启动录音。请检查麦克风是否已连接，然后在'
              '「系统设置 › 声音 › 输入」中选择输入设备后重试。',
        ),
      );
    }
  }

  Future<void> pause() async {
    if (_phase != RecordingPhase.recording) return;
    try {
      await _recorder?.pause();
      _stopwatch.stop();
      _elapsed = _stopwatch.elapsed;
      _phase = RecordingPhase.paused;
      notifyListeners();
    } catch (error) {
      _fail(friendlyRecordingError(error, fallback: '暂停录音失败，请重试。'));
    }
  }

  Future<void> resume() async {
    if (_phase != RecordingPhase.paused) return;
    try {
      await _recorder?.resume();
      _stopwatch.start();
      _phase = RecordingPhase.recording;
      notifyListeners();
    } catch (error) {
      _fail(
        friendlyRecordingError(error, fallback: '继续录音失败。请检查麦克风是否仍然连接，然后重试。'),
      );
    }
  }

  Future<String?> stop() async {
    if (_phase != RecordingPhase.recording && _phase != RecordingPhase.paused) {
      return null;
    }
    _phase = RecordingPhase.stopping;
    _ticker?.cancel();
    _stopwatch.stop();
    _elapsed = _stopwatch.elapsed;
    notifyListeners();
    try {
      final path = await _recorder?.stop() ?? _filePath;
      _filePath = path;
      if (path == null || !File(path).existsSync()) {
        _fail('录音文件没有生成，请重试。');
        return null;
      }
      _phase = RecordingPhase.processing;
      notifyListeners();
      await onStopped(path, _titleFor(path));
      return path;
    } catch (error, stack) {
      AppLogger.instance.warn(
        'recording',
        'Failed to stop microphone',
        error: error,
        stackTrace: stack,
      );
      _fail(
        friendlyRecordingError(error, fallback: '保存录音失败，请重试；如果反复失败，请检查磁盘空间。'),
      );
      return null;
    }
  }

  /// Stops capture without starting a transcription. Used by the tray's quit
  /// path so a recording in progress is preserved as an attachment.
  Future<String?> stopForQuit() async {
    if (!isActive) return null;
    _ticker?.cancel();
    _stopwatch.stop();
    try {
      final path = await _recorder?.stop() ?? _filePath;
      _phase = RecordingPhase.idle;
      notifyListeners();
      return path != null && File(path).existsSync() ? path : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> cancel() async {
    _ticker?.cancel();
    _stopwatch.stop();
    try {
      await _recorder?.cancel();
    } catch (_) {}
    final path = _filePath;
    if (path != null) {
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
    _filePath = null;
    _phase = RecordingPhase.idle;
    _elapsed = Duration.zero;
    _error = null;
    notifyListeners();
  }

  void finishProcessing({bool success = true, String? message}) {
    if (_phase != RecordingPhase.processing) return;
    _phase = success ? RecordingPhase.idle : RecordingPhase.error;
    _error = success ? null : message;
    if (success) _elapsed = Duration.zero;
    notifyListeners();
  }

  void markProcessing() {
    if (_phase == RecordingPhase.processing) return;
    _phase = RecordingPhase.processing;
    notifyListeners();
  }

  void _fail(String message) {
    _ticker?.cancel();
    _stopwatch.stop();
    _phase = RecordingPhase.error;
    _error = message;
    notifyListeners();
  }

  String _titleFor(String path) {
    final stamp = _startedAt ?? DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    final suffix = _encoderExtension == 'wav' ? 'WAV' : 'M4A';
    return '录音笔记 ${stamp.year}-${two(stamp.month)}-${two(stamp.day)} '
        '${two(stamp.hour)}:${two(stamp.minute)}（$suffix）';
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _stopwatch.stop();
    _recorder?.dispose();
    super.dispose();
  }
}
