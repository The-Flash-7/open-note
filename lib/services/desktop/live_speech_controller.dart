// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../core/logger.dart';
import 'live_transcript_cleaner.dart';
import 'speech_bridge.dart';

enum LiveSpeechPhase { idle, starting, listening, stopping, processing, error }

/// Runs macOS Speech recognition and writes the current transcription to a
/// temporary text file. The note itself is only created when recognition
/// stops, so the RAG index is not rebuilt for every partial sentence.
class LiveSpeechController extends ChangeNotifier {
  LiveSpeechController({required this.rootDirectory, required this.onFinished});

  final Directory rootDirectory;
  final Future<void> Function(String text, String tempPath) onFinished;

  final SpeechBridge _bridge = SpeechBridge();
  Timer? _pollTimer;
  Timer? _clockTimer;
  Stopwatch _stopwatch = Stopwatch();
  LiveSpeechPhase _phase = LiveSpeechPhase.idle;
  String _text = '';
  String? _tempPath;
  String? _error;
  bool _onDevice = false;
  DateTime? _startedAt;
  Duration _elapsed = Duration.zero;
  Future<void> _writeChain = Future<void>.value();

  LiveSpeechPhase get phase => _phase;
  String get text => _text;
  String? get tempPath => _tempPath;
  String? get error => _error;
  bool get onDevice => _onDevice;
  DateTime? get startedAt => _startedAt;
  Duration get elapsed => _elapsed;
  bool get isActive =>
      _phase == LiveSpeechPhase.listening ||
      _phase == LiveSpeechPhase.starting ||
      _phase == LiveSpeechPhase.stopping;

  String get statusLabel => switch (_phase) {
    LiveSpeechPhase.idle => '未开始',
    LiveSpeechPhase.starting => '正在启动系统语音识别…',
    LiveSpeechPhase.listening => '正在实时转录',
    LiveSpeechPhase.stopping => '正在结束转录…',
    LiveSpeechPhase.processing => '正在整理成笔记…',
    LiveSpeechPhase.error => '实时转录失败',
  };

  /// Removes old temporary transcripts left by crashes, failed starts or
  /// previous app versions. Called once at tray startup, before any session.
  static Future<void> cleanupStaleFiles(
    Directory rootDirectory, {
    Duration maxAge = const Duration(days: 7),
    int maxFiles = 30,
  }) async {
    final directory = Directory(p.join(rootDirectory.path, 'live_speech'));
    if (!await directory.exists()) return;
    try {
      final files =
          (await directory.list().toList()).whereType<File>().where((file) {
            final name = p.basename(file.path);
            return name.startsWith('live-') && name.endsWith('.txt');
          }).toList()..sort(
            (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
          );
      final cutoff = DateTime.now().subtract(maxAge);
      var kept = 0;
      var removed = 0;
      for (final file in files) {
        final empty = await file.length() == 0;
        final stale = file.lastModifiedSync().isBefore(cutoff);
        if (!empty && !stale && kept < maxFiles) {
          kept++;
          continue;
        }
        try {
          await file.delete();
          removed++;
        } catch (_) {}
      }
      if (removed > 0) {
        AppLogger.instance.info(
          'speech',
          'Cleaned $removed stale live transcript files',
        );
      }
    } catch (error, stack) {
      AppLogger.instance.warn(
        'speech',
        'Failed to clean live transcript files',
        error: error,
        stackTrace: stack,
      );
    }
  }

  /// Deletes the temporary transcript after it has been copied into a note or
  /// abandoned. The note attachment is a copy, so the original is disposable.
  Future<void> discardTempFile() async {
    final path = _tempPath;
    _tempPath = null;
    if (path == null || path.isEmpty) return;
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (error) {
      AppLogger.instance.warn(
        'speech',
        'Failed to delete live transcript temp file',
        error: error,
      );
    }
  }

  /// Clears a previous failure when the panel is reopened; an in-flight
  /// transcription is never touched. Keeps the popover from showing a stale
  /// "no speech service" error after it was closed and opened again.
  void resetIfIdle() {
    if (_phase != LiveSpeechPhase.idle && _phase != LiveSpeechPhase.error) {
      return;
    }
    if (_phase == LiveSpeechPhase.idle &&
        _error == null &&
        _text.isEmpty &&
        _tempPath == null &&
        _elapsed == Duration.zero) {
      return;
    }
    _phase = LiveSpeechPhase.idle;
    _error = null;
    _text = '';
    unawaited(discardTempFile());
    _startedAt = null;
    _elapsed = Duration.zero;
    notifyListeners();
  }

  Future<void> start() async {
    if (_phase != LiveSpeechPhase.idle && _phase != LiveSpeechPhase.error) {
      return;
    }
    _phase = LiveSpeechPhase.starting;
    _error = null;
    _text = '';
    _elapsed = Duration.zero;
    notifyListeners();

    final directory = Directory(p.join(rootDirectory.path, 'live_speech'));
    await directory.create(recursive: true);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    _tempPath = p.join(directory.path, 'live-$stamp.txt');
    try {
      await File(_tempPath!).writeAsString('', flush: true);
    } catch (error) {
      _fail('无法创建临时转录文件：$error');
      return;
    }

    final result = await _bridge.start();
    if (result == null) {
      _fail('当前系统没有可用的 Speech 服务。');
      return;
    }
    if (result['ok'] != true) {
      _fail((result['error'] ?? '无法启动系统语音识别').toString());
      return;
    }

    _onDevice = result['onDevice'] == true;
    _startedAt = DateTime.now();
    _stopwatch = Stopwatch()..start();
    _phase = LiveSpeechPhase.listening;
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      unawaited(_poll());
    });
    _clockTimer?.cancel();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_phase != LiveSpeechPhase.listening) return;
      _elapsed = _stopwatch.elapsed;
      notifyListeners();
    });
    notifyListeners();
  }

  Future<void> _poll() async {
    if (_phase != LiveSpeechPhase.listening) return;
    final result = await _bridge.poll();
    if (result == null || _phase != LiveSpeechPhase.listening) return;
    final text = (result['text'] ?? '').toString();
    if (result['state'] == 'error') {
      _fail((result['error'] ?? '系统语音识别中断').toString());
      return;
    }
    if (text.isNotEmpty && text != _text) {
      _text = text;
      _elapsed = _stopwatch.elapsed;
      _queueFlush(text);
      notifyListeners();
    }
  }

  void _queueFlush(String text) {
    final path = _tempPath;
    if (path == null) return;
    _writeChain = _writeChain.then((_) async {
      try {
        await File(path).writeAsString(text, flush: true);
      } catch (error) {
        AppLogger.instance.warn(
          'speech',
          'Failed to flush live transcript',
          error: error,
        );
      }
    });
  }

  Future<void> stop() async {
    if (_phase != LiveSpeechPhase.listening) return;
    _phase = LiveSpeechPhase.stopping;
    _pollTimer?.cancel();
    _clockTimer?.cancel();
    _stopwatch.stop();
    _elapsed = _stopwatch.elapsed;
    notifyListeners();

    String finalText = _text;
    try {
      final result = await _bridge.stop().timeout(const Duration(seconds: 8));
      if (result != null) {
        final text = (result['text'] ?? '').toString();
        // Never let a short final hypothesis truncate a longer live transcript
        // that is already on screen.
        if (text.isNotEmpty && text.length >= finalText.length) {
          finalText = text;
        }
        if (result['ok'] == false && finalText.isEmpty) {
          _fail((result['error'] ?? '系统语音识别没有返回文本').toString());
          return;
        }
      }
    } catch (error) {
      AppLogger.instance.warn('speech', 'Stopping Speech failed', error: error);
      if (finalText.isEmpty) {
        _fail('结束实时转录失败：$error');
        return;
      }
    }

    if (finalText.trim().isEmpty) {
      _fail('没有识别到语音，未生成笔记。');
      return;
    }
    finalText = cleanLiveTranscript(finalText);
    _text = finalText;
    await _writeChain;
    final path = _tempPath;
    if (path != null) {
      try {
        await File(path).writeAsString(finalText, flush: true);
      } catch (_) {}
    }
    _phase = LiveSpeechPhase.processing;
    notifyListeners();
    try {
      await onFinished(finalText, path ?? '');
      await discardTempFile();
      _phase = LiveSpeechPhase.idle;
      _elapsed = Duration.zero;
      // The note now owns the transcript. Leaving the text here would make
      // "Quit OpenNote" create a second "退出时保存" note later.
      _text = '';
      notifyListeners();
    } catch (error, stack) {
      AppLogger.instance.warn(
        'speech',
        'Creating note from Speech failed',
        error: error,
        stackTrace: stack,
      );
      _fail('整理实时转录失败：$error');
    }
  }

  Future<String> stopForQuit() async {
    if (!isActive) return '';
    _pollTimer?.cancel();
    _clockTimer?.cancel();
    _stopwatch.stop();
    try {
      final result = await _bridge.stop().timeout(const Duration(seconds: 3));
      if (result != null) {
        final text = (result['text'] ?? '').toString();
        if (text.length >= _text.length) _text = text;
      }
    } catch (_) {}
    _text = cleanLiveTranscript(_text);
    if (_tempPath != null) {
      try {
        await File(_tempPath!).writeAsString(_text, flush: true);
      } catch (_) {}
    }
    final text = _text;
    _text = '';
    _phase = LiveSpeechPhase.idle;
    notifyListeners();
    return text;
  }

  void _fail(String message) {
    _pollTimer?.cancel();
    _clockTimer?.cancel();
    _stopwatch.stop();
    _phase = LiveSpeechPhase.error;
    _error = message;
    unawaited(discardTempFile());
    notifyListeners();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _clockTimer?.cancel();
    _stopwatch.stop();
    super.dispose();
  }
}
