// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../app/app_services.dart';
import '../../core/cancellation.dart';
import '../../core/logger.dart';
import '../../core/platform_info.dart';
import '../../domain/note.dart';
import '../../domain/transcription_language.dart';
import '../../services/media/media_tool_manager.dart';
import '../../ui/i18n/app_localizations.dart';
import 'live_speech_controller.dart';
import 'panel_protocol.dart';
import 'quick_panel_manager.dart';
import 'recording_controller.dart';

class TrayMediaTask {
  TrayMediaTask({
    required this.id,
    required this.kind,
    required this.title,
    required this.status,
  });

  final String id;
  final String kind;
  final String title;
  String status;
  String message = '';
  double? fraction;
  String? noteId;
  String? error;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind,
    'title': title,
    'status': status,
    'message': message,
    'fraction': fraction,
    'noteId': noteId,
    'error': error,
  };
}

/// Coordinates the tray panels with the app services. The panel window is a
/// thin client; media work, recording, Speech and note creation all happen
/// here, in the engine that owns the database.
class TrayFeatureController {
  TrayFeatureController({
    required this.services,
    required this.onShowMain,
    this.onInlinePanel,
    this.onRecordingChanged,
    this.onSpeechChanged,
  }) {
    recording = RecordingController(
      rootDirectory: services.database.rootDirectory,
      onStopped: _onRecordingStopped,
    )..addListener(_recordingChanged);
    speech = LiveSpeechController(
      rootDirectory: services.database.rootDirectory,
      onFinished: _onSpeechFinished,
    )..addListener(_speechChanged);
  }

  final AppServices services;
  final VoidCallback onShowMain;

  /// Windows/Linux show quick actions inside the main window instead of the
  /// secondary popover; see the inline panel dialogs.
  final Future<void> Function(TrayPanelMode mode)? onInlinePanel;
  final ValueChanged<RecordingController>? onRecordingChanged;
  final ValueChanged<LiveSpeechController>? onSpeechChanged;

  late final RecordingController recording;
  late final LiveSpeechController speech;

  String _t(String source) => AppLocalizations.translateForLanguage(
    services.settings.settings.locale,
    source,
  );
  QuickPanelManager? _panel;
  TrayMediaTask? _mediaTask;
  CancellationToken? _mediaToken;
  bool _mediaBusy = false;
  DateTime _lastProgressPush = DateTime.fromMillisecondsSinceEpoch(0);

  TrayPanelMode? get openPanelMode => _panel?.mode;

  /// The running capture feature whose panel a tray click should reveal.
  /// Recording wins if both somehow overlap because it owns the live mic.
  TrayPanelMode? get activeCaptureMode => trayActiveCaptureMode(
    recording: recording.isActive,
    speech: speech.isActive,
  );

  void bindPanel(QuickPanelManager panel) {
    _panel = panel;
  }

  Future<void> init() async {
    await _panel?.init();
    unawaited(
      LiveSpeechController.cleanupStaleFiles(services.database.rootDirectory),
    );
    _recordingChanged();
    _speechChanged();
    // The first secondary-engine boot is the slow part of opening a tray
    // panel. Start it after the main window has settled so the first menu
    // action feels immediate.
    unawaited(
      Future<void>.delayed(const Duration(seconds: 2), () async {
        await prepare();
      }),
    );
  }

  Future<void> prepare() async {
    try {
      final settings = services.settings.settings;
      await _panel?.prepare(locale: settings.locale, theme: settings.themeMode);
    } catch (error, stack) {
      AppLogger.instance.warn(
        'tray',
        'Failed to prepare tray panel',
        error: error,
        stackTrace: stack,
      );
    }
  }

  bool get isMacOS => PlatformInfo.detect().kind == PlatformKind.macos;

  Future<void> open(TrayPanelMode mode, {Rect? anchor}) async {
    // The panel window is hidden, not recreated, so a failed start would keep
    // its error text on screen the next time it opens. Reset finished sessions
    // only: an active recording/transcription must survive closing the panel.
    switch (mode) {
      case TrayPanelMode.recording:
        recording.resetIfIdle();
      case TrayPanelMode.realtime:
        speech.resetIfIdle();
      case TrayPanelMode.quickCapture:
      case TrayPanelMode.mediaImport:
        break;
    }
    final inline = onInlinePanel;
    final kind = PlatformInfo.detect().kind;
    if (inline != null &&
        (kind == PlatformKind.windows || kind == PlatformKind.linux)) {
      await inline(mode);
      return;
    }
    final settings = services.settings.settings;
    await _panel?.open(
      mode,
      locale: settings.locale,
      theme: settings.themeMode,
      anchor: anchor,
    );
    await _push('snapshot', snapshot());
  }

  Future<void> closePanel() async {
    await _panel?.close();
  }

  Future<Object?> handlePanelCall(
    String method,
    Map<String, Object?> arguments,
  ) async {
    switch (method) {
      case 'snapshot':
        return snapshot();
      case 'quick.capture':
        return _quickCapture(arguments);
      case 'media.start':
        return _startMedia(arguments);
      case 'media.cancel':
        return _cancelMedia();
      case 'recording.start':
        final language = normalizeTranscriptionLanguage(
          (arguments['language'] ?? '').toString().isEmpty
              ? services.settings.settings.transcriptionLanguage
              : arguments['language']?.toString(),
        );
        await recording.start(language: language);
        return snapshot();
      case 'recording.pause':
        await recording.pause();
        return snapshot();
      case 'recording.resume':
        await recording.resume();
        return snapshot();
      case 'recording.stop':
        await recording.stop();
        return snapshot();
      case 'recording.cancel':
        await recording.cancel();
        return snapshot();
      case 'speech.start':
        if (!isMacOS) {
          return {'ok': false, 'error': '实时转录仅支持 macOS'};
        }
        await speech.start();
        return snapshot();
      case 'speech.stop':
        await speech.stop();
        return snapshot();
      case 'open.main':
        onShowMain();
        return {'ok': true};
      default:
        return {'ok': false, 'error': '未知操作：$method'};
    }
  }

  Map<String, Object?> snapshot() => {
    'platform': PlatformInfo.detect().kind.name,
    'transcriptionLanguage': normalizeTranscriptionLanguage(
      services.settings.settings.transcriptionLanguage,
    ),
    'recording': {
      'phase': recording.phase.name,
      'status': recording.statusLabel,
      'elapsedMs': recording.elapsed.inMilliseconds,
      'error': recording.error,
      'isActive': recording.isActive,
      'filePath': recording.filePath,
    },
    'speech': {
      'phase': speech.phase.name,
      'status': speech.statusLabel,
      'elapsedMs': speech.elapsed.inMilliseconds,
      'text': speech.text,
      'error': speech.error,
      'isActive': speech.isActive,
      'onDevice': speech.onDevice,
    },
    'media': _mediaTask?.toJson(),
  };

  Future<Object?> _quickCapture(Map<String, Object?> arguments) async {
    final content = (arguments['content'] ?? '').toString().trim();
    if (content.isEmpty) {
      return {'ok': false, 'error': '写点什么再保存吧'};
    }
    final title = (arguments['title'] ?? '').toString().trim();
    try {
      final note = await services.noteService.create(
        title: title.isEmpty ? null : title,
        content: content,
        format: services.settings.settings.defaultNoteFormat,
        sourceType: NoteSourceType.manual,
      );
      return {'ok': true, 'noteId': note.id, 'title': note.title};
    } catch (error) {
      return {'ok': false, 'error': '保存失败：$error'};
    }
  }

  Future<Object?> _startMedia(Map<String, Object?> arguments) async {
    if (_mediaBusy) {
      return {'ok': false, 'error': '已有转换任务正在进行，请等它完成'};
    }
    final path = (arguments['path'] ?? '').toString().trim();
    final url = (arguments['url'] ?? '').toString().trim();
    if (path.isEmpty && url.isEmpty) {
      return {'ok': false, 'error': '请选择文件或粘贴链接'};
    }
    final title = (arguments['title'] ?? '').toString().trim();
    final settings = services.settings.settings;
    final language = normalizeTranscriptionLanguage(
      (arguments['language'] ?? '').toString().isEmpty
          ? settings.transcriptionLanguage
          : arguments['language']?.toString(),
    );
    final id = _beginTranscription(
      path: path.isEmpty ? null : path,
      url: url.isEmpty ? null : url,
      title: title.isEmpty ? null : title,
      kind: 'media',
      sourceType: NoteSourceType.video,
      sourceLabel: path.isEmpty ? '网络音视频' : '本地文件',
      language: language,
      // The tray popover has no mode/timestamp controls of its own. It must use
      // the same 设置 → 音视频导入 preferences as the main wizard instead of
      // hard-coded 平衡 + timestamps on.
      formatMode: settings.mediaFormatMode,
      modelTier: settings.mediaModel,
      timestamps: settings.mediaTimestamps,
    );
    return {'ok': true, 'taskId': id};
  }

  Future<Object?> _cancelMedia() async {
    if (!_mediaBusy) return {'ok': true};
    _mediaToken?.cancel('用户取消');
    _mediaTask
      ?..status = 'cancelled'
      ..message = '已取消';
    services.mediaImport.cancel();
    _push('snapshot', snapshot());
    return {'ok': true};
  }

  String? _beginTranscription({
    String? path,
    String? url,
    String? title,
    required String kind,
    required NoteSourceType sourceType,
    required String sourceLabel,
    required String language,
    String? formatMode,
    String? modelTier,
    bool? timestamps,
  }) {
    if (_mediaBusy) {
      if (kind == 'recording') {
        recording.finishProcessing(success: false, message: '已有转换任务正在进行');
      }
      return null;
    }
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final displayTitle = title ?? (path == null ? '音视频笔记' : p.basename(path));
    final task = TrayMediaTask(
      id: id,
      kind: kind,
      title: displayTitle,
      status: 'queued',
    )..message = '准备开始…';
    _mediaTask = task;
    _mediaToken = CancellationToken();
    _mediaBusy = true;
    final settings = services.settings.settings;
    unawaited(
      _runTranscription(
        task: task,
        token: _mediaToken!,
        path: path,
        url: url,
        title: title,
        sourceType: sourceType,
        sourceLabel: sourceLabel,
        language: language,
        formatMode: formatMode ?? settings.mediaFormatMode,
        modelTier: modelTier ?? settings.mediaModel,
        timestamps: timestamps ?? settings.mediaTimestamps,
      ),
    );
    _push('snapshot', snapshot());
    return id;
  }

  Future<void> _runTranscription({
    required TrayMediaTask task,
    required CancellationToken token,
    required String? path,
    required String? url,
    required String? title,
    required NoteSourceType sourceType,
    required String sourceLabel,
    required String language,
    required String formatMode,
    required String modelTier,
    required bool timestamps,
  }) async {
    try {
      task.status = 'running';
      task.message = path == null ? '正在下载音频…' : '正在准备音频…';
      _push('snapshot', snapshot());
      final result = path == null
          ? await services.mediaImport.importUrl(
              url!,
              titleOverride: title,
              formatMode: formatMode,
              modelTier: modelTier,
              timestamps: timestamps,
              language: language,
              cancellationToken: token,
              onProgress: _progressFor(task),
            )
          : await services.mediaImport.importFile(
              path,
              titleOverride: title,
              formatMode: formatMode,
              modelTier: modelTier,
              timestamps: timestamps,
              sourceType: sourceType,
              sourceLabel: sourceLabel,
              language: language,
              cancellationToken: token,
              onProgress: _progressFor(task),
            );
      task
        ..status = 'done'
        ..message = '笔记已生成'
        ..fraction = 1
        ..noteId = result.noteId;
      if (task.kind == 'recording' && path != null) {
        try {
          final recording = File(path);
          if (await recording.exists()) await recording.delete();
        } catch (_) {
          // The note already owns a copy of the audio. A leftover file is not
          // worth failing the successful transcription over.
        }
      }
      _push('snapshot', snapshot());
      await services.system.notify(
        title: _t('笔记已生成'),
        body: _t('《${result.title}》已保存到 OpenNote'),
      );
    } catch (error, stack) {
      if (token.isCancelled || error is OperationCancelledException) {
        task
          ..status = 'cancelled'
          ..message = '已取消';
      } else {
        AppLogger.instance.warn(
          'tray',
          'Background transcription failed',
          error: error,
          stackTrace: stack,
        );
        task
          ..status = 'error'
          ..message = '转换失败'
          ..error = '$error';
        await services.system.notify(
          title: _t('转换失败'),
          body: task.error == null ? _t('请稍后重试') : _t(task.error!),
        );
      }
      _push('snapshot', snapshot());
    } finally {
      _mediaBusy = false;
      _mediaToken = null;
      if (task.kind == 'recording') {
        recording.finishProcessing(
          success: task.status == 'done',
          message: task.error ?? task.message,
        );
      }
      _push('snapshot', snapshot());
    }
  }

  void Function(MediaProgress progress) _progressFor(TrayMediaTask task) {
    return (progress) {
      task
        ..status = 'running'
        ..message = progress.message
        ..fraction = progress.fraction;
      final now = DateTime.now();
      if (now.difference(_lastProgressPush).inMilliseconds < 180) return;
      _lastProgressPush = now;
      _push('snapshot', snapshot());
    };
  }

  Future<void> _onRecordingStopped(String path, String title) async {
    _beginTranscription(
      path: path,
      title: title,
      kind: 'recording',
      sourceType: NoteSourceType.audio,
      sourceLabel: '麦克风录音',
      language: recording.language,
    );
  }

  Future<void> _onSpeechFinished(String text, String tempPath) async {
    final now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    final title =
        '实时转录 ${now.year}-${two(now.month)}-${two(now.day)} '
        '${two(now.hour)}:${two(now.minute)}';
    final result = await services.mediaImport.createNoteFromTranscript(
      title: title,
      text: text,
      sourceLabel: '麦克风 · macOS Speech',
      engineLabel: 'macOS Speech',
      sourceType: NoteSourceType.audio,
      tempTranscriptPath: tempPath,
      duration: speech.elapsed,
      formatMode: services.settings.settings.mediaFormatMode,
    );
    await services.system.notify(
      title: _t('笔记已生成'),
      body: _t('《${result.title}》已保存到 OpenNote'),
    );
    // LiveSpeechController deletes the temp file after this callback returns.
    _push('snapshot', snapshot());
  }

  Future<void> _push(String type, Map<String, Object?> data) async {
    await _panel?.sendEvent(type, data);
  }

  void _recordingChanged() {
    onRecordingChanged?.call(recording);
    unawaited(_push('snapshot', snapshot()));
  }

  void _speechChanged() {
    onSpeechChanged?.call(speech);
    unawaited(_push('snapshot', snapshot()));
  }

  /// Called by the tray's Quit action before services.dispose(). Anything that
  /// would otherwise be lost is preserved as a plain note/attachment.
  Future<void> shutdown() async {
    services.mediaImport.cancel();
    final recordingPath = await recording.stopForQuit();
    if (recordingPath != null) {
      try {
        final note = await services.noteService.create(
          title: '录音（退出时保存）',
          content: '> 退出 OpenNote 时保存的录音文件。可稍后用「音视频转笔记」重新转写。',
          sourceType: NoteSourceType.audio,
          sourceTitle: '麦克风录音',
        );
        await services.attachmentStore.saveFile(
          noteId: note.id,
          sourcePath: recordingPath,
          fileName: p.basename(recordingPath),
        );
      } catch (error) {
        AppLogger.instance.warn(
          'tray',
          'Failed to preserve recording on quit',
          error: error,
        );
      }
    }
    final speechText = await speech.stopForQuit();
    if (speechText.trim().isNotEmpty) {
      var preserved = false;
      try {
        final note = await services.noteService.create(
          title: '实时转录（退出时保存）',
          content: speechText.trim(),
          sourceType: NoteSourceType.audio,
          sourceTitle: 'macOS Speech',
        );
        final path = speech.tempPath;
        if (path != null && File(path).existsSync()) {
          await services.attachmentStore.saveFile(
            noteId: note.id,
            sourcePath: path,
            fileName: 'live-transcript.md',
            mimeType: 'text/markdown',
          );
        }
        preserved = true;
      } catch (error) {
        AppLogger.instance.warn(
          'tray',
          'Failed to preserve live transcript on quit',
          error: error,
        );
      }
      // Keep the file if saving failed, so the text still has a recovery
      // artifact on disk. Delete it only after the note has its own copy.
      if (preserved) await speech.discardTempFile();
    } else {
      await speech.discardTempFile();
    }
  }

  void dispose() {
    recording.dispose();
    speech.dispose();
  }
}
