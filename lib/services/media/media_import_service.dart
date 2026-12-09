// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../ai/ai_client.dart';
import '../../ai/models.dart';
import '../../core/cancellation.dart';
import '../../core/event_bus.dart';
import '../../core/logger.dart';
import '../../core/text_tools.dart';
import '../../domain/app_settings.dart';
import '../../domain/media_format_mode.dart';
import '../../domain/note.dart';
import '../../domain/transcription_language.dart';
import '../../services/attachment_store.dart';
import '../../services/note_service.dart';
import '../../services/web_service.dart';
import 'media_note_formatter.dart';
import 'media_prompt.dart';
import 'media_tool_manager.dart';

class MediaProbe {
  const MediaProbe({
    required this.url,
    required this.title,
    this.duration,
    this.uploader,
    this.thumbnail,
    this.extractor,
    this.webpageUrl,
    this.isAudioOnly = false,
  });

  final String url;
  final String title;
  final Duration? duration;
  final String? uploader;
  final String? thumbnail;
  final String? extractor;
  final String? webpageUrl;
  final bool isAudioOnly;
}

class TranscriptSegment {
  const TranscriptSegment({
    required this.startMs,
    required this.endMs,
    required this.text,
  });

  final int startMs;
  final int endMs;
  final String text;
}

class Transcript {
  const Transcript({
    required this.segments,
    required this.text,
    this.durationMs,
  });

  final List<TranscriptSegment> segments;
  final String text;
  final int? durationMs;
}

class MediaImportResult {
  const MediaImportResult({
    required this.noteId,
    required this.title,
    required this.transcript,
    this.audioPath,
    this.duration,
  });

  final String noteId;
  final String title;
  final Transcript transcript;
  final String? audioPath;
  final Duration? duration;
}

class MediaImportService {
  MediaImportService({
    required this.rootDirectory,
    required this.tools,
    required this.settings,
    required this.noteService,
    required this.attachmentStore,
    required this.events,
    required this.aiClient,
    required this.web,
  });

  final Directory rootDirectory;
  final MediaToolManager tools;
  final AppSettings Function() settings;
  final NoteService noteService;
  final AttachmentStore attachmentStore;
  final EventBus events;
  final AiClient? Function() aiClient;
  final WebService web;

  Process? _activeProcess;

  Future<MediaProbe> probe(String url) async {
    final ytDlp = tools.tools[MediaTool.ytDlp]?.path;
    if (ytDlp != null) {
      final result = await Process.run(ytDlp, [
        '--dump-single-json',
        '--no-playlist',
        '--no-warnings',
        '--socket-timeout',
        '20',
        ..._cookieArgs(),
        url,
      ]).timeout(const Duration(seconds: 45));
      if (result.exitCode == 0) {
        try {
          final json = jsonDecode(result.stdout.toString());
          if (json is Map) {
            return MediaProbe(
              url: url,
              title: (json['title'] ?? '未命名视频').toString(),
              duration: (json['duration'] as num?) == null
                  ? null
                  : Duration(seconds: (json['duration'] as num).round()),
              uploader: json['uploader']?.toString(),
              thumbnail: json['thumbnail']?.toString(),
              extractor: json['extractor']?.toString(),
              webpageUrl: json['webpage_url']?.toString(),
              isAudioOnly: (json['vcodec'] == null || json['vcodec'] == 'none'),
            );
          }
        } catch (error) {
          AppLogger.instance.debug('media', 'yt-dlp JSON parse failed: $error');
        }
      }
    }
    // Fallback: inspect page metadata. This cannot resolve authenticated media,
    // but gives the wizard a usable title and a clear error later.
    try {
      final article = await web.extractArticle(url);
      return MediaProbe(
        url: url,
        title: article.title,
        webpageUrl: url,
        extractor: 'web',
      );
    } catch (error) {
      throw StateError('无法识别该链接：$error');
    }
  }

  Future<MediaImportResult> importUrl(
    String url, {
    String? titleOverride,
    String formatMode = MediaFormatModes.smart,
    String modelTier = 'base',
    bool timestamps = true,
    String? language,
    void Function(MediaProgress progress)? onProgress,
    CancellationToken? cancellationToken,
  }) async {
    cancellationToken?.throwIfCancelled();
    final languageCode = normalizeTranscriptionLanguage(
      language ?? settings().transcriptionLanguage,
    );
    final runId = DateTime.now().microsecondsSinceEpoch.toString();
    AppLogger.instance.info(
      'media',
      'URL import started',
      data: {
        'runId': runId,
        'mode': formatMode,
        'model': modelTier,
        'timestamps': timestamps,
        'language': languageCode,
        'url': _safeUrl(url),
      },
    );
    await tools.ensureAll(onProgress: onProgress);
    final ytDlp = tools.tools[MediaTool.ytDlp]?.path;
    final ffmpeg = tools.tools[MediaTool.ffmpeg]?.path;
    final whisper = tools.tools[MediaTool.whisper]?.path;
    if (ytDlp == null || ffmpeg == null) {
      throw StateError('缺少 yt-dlp 或 FFmpeg，无法导入链接');
    }
    if (whisper == null) {
      throw StateError('缺少 whisper.cpp，无法在本地转录');
    }

    final probe = await this.probe(url);
    AppLogger.instance.info(
      'media',
      'Probe finished',
      data: {
        'runId': runId,
        'titleLength': probe.title.length,
        'durationMs': probe.duration?.inMilliseconds,
        'extractor': probe.extractor,
      },
    );
    final work = await _workDirectory();
    onProgress?.call(
      const MediaProgress(stage: 'download', message: '正在下载音频…', fraction: 0),
    );
    final outputTemplate = p.join(work.path, 'source.%(ext)s');
    final args = [
      '--no-playlist',
      '--newline',
      '--no-warnings',
      '-f',
      'bestaudio/best',
      '-o',
      outputTemplate,
      '--socket-timeout',
      '30',
      ..._cookieArgs(),
      url,
    ];
    await _run(
      ytDlp,
      args,
      onProgress: (line) {
        final match = RegExp(r'\[download\]\s+([\d.]+)%').firstMatch(line);
        if (match != null) {
          final value = double.tryParse(match.group(1)!) ?? 0;
          onProgress?.call(
            MediaProgress(
              stage: 'download',
              message: '正在下载音频… ${value.toStringAsFixed(0)}%',
              fraction: (value / 100).clamp(0, 1),
            ),
          );
        }
      },
      cancellationToken: cancellationToken,
    );

    final source = _findMediaFile(work);
    if (source == null) throw StateError('下载完成但没有找到媒体文件');
    AppLogger.instance.info(
      'media',
      'Media downloaded',
      data: {'runId': runId, 'bytes': source.lengthSync()},
    );

    final wav = File(p.join(work.path, 'audio.wav'));
    onProgress?.call(
      const MediaProgress(stage: 'extract', message: '正在提取音频…', fraction: 0.1),
    );
    await _extractAudio(
      ffmpeg: ffmpeg,
      input: source,
      wav: wav,
      totalDuration: probe.duration,
      cancellationToken: cancellationToken,
      onProgress: onProgress,
    );
    AppLogger.instance.info(
      'media',
      'Audio extracted',
      data: {'runId': runId, 'wavBytes': wav.lengthSync()},
    );

    final modelPath = await tools.downloadModel(
      modelTier,
      onProgress: onProgress,
    );
    AppLogger.instance.info(
      'media',
      'Whisper model ready',
      data: {'runId': runId, 'tier': modelTier, 'path': modelPath},
    );
    final transcript = await _transcribe(
      whisper: whisper,
      model: File(modelPath),
      wav: wav,
      totalDuration: probe.duration,
      language: languageCode,
      cancellationToken: cancellationToken,
      onProgress: onProgress,
    );
    AppLogger.instance.info(
      'media',
      'Transcription finished',
      data: {
        'runId': runId,
        'segments': transcript.segments.length,
        'chars': transcript.text.length,
        'durationMs': transcript.durationMs,
      },
    );

    final formatted = await _format(
      transcript: transcript,
      title: titleOverride ?? probe.title,
      url: url,
      mode: formatMode,
      timestamps: timestamps,
      duration: probe.duration,
      language: languageCode,
      cancellationToken: cancellationToken,
    );
    AppLogger.instance.info(
      'media',
      'Note formatted',
      data: {'runId': runId, 'mode': formatMode, 'chars': formatted.length},
    );

    final note = await noteService.create(
      title: titleOverride ?? probe.title,
      content: formatted,
      sourceType: NoteSourceType.video,
      sourceUrl: url,
      sourceTitle: probe.uploader ?? probe.extractor,
    );
    AppLogger.instance.info(
      'media',
      'Note created',
      data: {
        'runId': runId,
        'noteId': note.id,
        'titleLength': note.title.length,
      },
    );

    // Attach the source audio and the raw transcript for traceability.
    try {
      await attachmentStore.saveFile(
        noteId: note.id,
        sourcePath: source.path,
        fileName: p.basename(source.path),
        mimeType: 'audio/mp4',
      );
      final transcriptFile = File(p.join(work.path, 'transcript.md'));
      await transcriptFile.writeAsString(transcript.text);
      await attachmentStore.saveFile(
        noteId: note.id,
        sourcePath: transcriptFile.path,
        fileName: 'transcript.md',
        mimeType: 'text/markdown',
      );
    } catch (error) {
      AppLogger.instance.warn('media', 'Failed to attach media', error: error);
    }

    events.publish(
      DomainEvent(
        type: 'media.imported',
        payload: {
          'noteId': note.id,
          'title': note.title,
          'source': url,
          'durationMs': probe.duration?.inMilliseconds,
        },
      ),
    );

    onProgress?.call(
      const MediaProgress(stage: 'done', message: '笔记已生成', fraction: 1),
    );
    return MediaImportResult(
      noteId: note.id,
      title: note.title,
      transcript: transcript,
      audioPath: source.path,
      duration: probe.duration,
    );
  }

  Future<MediaImportResult> importFile(
    String path, {
    String? titleOverride,
    String formatMode = MediaFormatModes.smart,
    String modelTier = 'base',
    bool timestamps = true,
    NoteSourceType sourceType = NoteSourceType.video,
    String? sourceLabel,
    String? language,
    void Function(MediaProgress progress)? onProgress,
    CancellationToken? cancellationToken,
  }) async {
    final languageCode = normalizeTranscriptionLanguage(
      language ?? settings().transcriptionLanguage,
    );
    final runId = DateTime.now().microsecondsSinceEpoch.toString();
    final source = File(path);
    final exists = source.existsSync();
    AppLogger.instance.info(
      'media',
      'Local import started',
      data: {
        'runId': runId,
        'mode': formatMode,
        'model': modelTier,
        'timestamps': timestamps,
        'language': languageCode,
        'sourceType': sourceType.name,
        'sourceName': p.basename(path),
        'sourceBytes': exists ? source.lengthSync() : null,
      },
    );
    await tools.ensureAll(onProgress: onProgress);
    final ffmpeg = tools.tools[MediaTool.ffmpeg]?.path;
    final whisper = tools.tools[MediaTool.whisper]?.path;
    if (ffmpeg == null || whisper == null) {
      throw StateError('缺少 FFmpeg 或 whisper.cpp');
    }
    if (!exists) throw StateError('文件不存在');
    final work = await _workDirectory();
    final copied = await source.copy(p.join(work.path, p.basename(path)));
    final wav = File(p.join(work.path, 'audio.wav'));
    onProgress?.call(
      const MediaProgress(stage: 'extract', message: '正在提取音频…', fraction: 0.1),
    );
    await _extractAudio(
      ffmpeg: ffmpeg,
      input: copied,
      wav: wav,
      totalDuration: null,
      cancellationToken: cancellationToken,
      onProgress: onProgress,
    );
    AppLogger.instance.info(
      'media',
      'Audio extracted',
      data: {'runId': runId, 'wavBytes': wav.lengthSync()},
    );
    final modelPath = await tools.downloadModel(
      modelTier,
      onProgress: onProgress,
    );
    AppLogger.instance.info(
      'media',
      'Whisper model ready',
      data: {'runId': runId, 'tier': modelTier, 'path': modelPath},
    );
    final transcript = await _transcribe(
      whisper: whisper,
      model: File(modelPath),
      wav: wav,
      totalDuration: null,
      language: languageCode,
      cancellationToken: cancellationToken,
      onProgress: onProgress,
    );
    AppLogger.instance.info(
      'media',
      'Transcription finished',
      data: {
        'runId': runId,
        'segments': transcript.segments.length,
        'chars': transcript.text.length,
        'durationMs': transcript.durationMs,
      },
    );
    final title = titleOverride ?? p.basenameWithoutExtension(path);
    final formatted = await _format(
      transcript: transcript,
      title: title,
      url: null,
      sourceLabel: sourceLabel ?? '本地文件',
      mode: formatMode,
      timestamps: timestamps,
      duration: transcript.durationMs == null
          ? null
          : Duration(milliseconds: transcript.durationMs!),
      language: languageCode,
      cancellationToken: cancellationToken,
    );
    AppLogger.instance.info(
      'media',
      'Note formatted',
      data: {'runId': runId, 'mode': formatMode, 'chars': formatted.length},
    );
    final note = await noteService.create(
      title: title,
      content: formatted,
      sourceType: sourceType,
      sourceTitle: sourceLabel ?? '本地文件',
    );
    AppLogger.instance.info(
      'media',
      'Note created',
      data: {
        'runId': runId,
        'noteId': note.id,
        'titleLength': note.title.length,
      },
    );
    try {
      await attachmentStore.saveFile(
        noteId: note.id,
        sourcePath: copied.path,
        fileName: p.basename(copied.path),
      );
    } catch (_) {}
    // The visible note no longer embeds the transcript, so keep the raw text
    // as an attachment for traceability and later re-processing.
    try {
      if (transcript.text.trim().isNotEmpty) {
        final transcriptFile = File(p.join(work.path, 'transcript.md'));
        await transcriptFile.writeAsString(transcript.text, flush: true);
        await attachmentStore.saveFile(
          noteId: note.id,
          sourcePath: transcriptFile.path,
          fileName: 'transcript.md',
          mimeType: 'text/markdown',
        );
      }
    } catch (error) {
      AppLogger.instance.warn(
        'media',
        'Failed to attach transcript',
        error: error,
      );
    }
    events.publish(
      DomainEvent(
        type: 'media.imported',
        payload: {'noteId': note.id, 'title': note.title},
      ),
    );
    onProgress?.call(
      const MediaProgress(stage: 'done', message: '笔记已生成', fraction: 1),
    );
    return MediaImportResult(
      noteId: note.id,
      title: note.title,
      transcript: transcript,
      audioPath: copied.path,
    );
  }

  String _safeUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return '<invalid-url>';
    return uri.replace(query: '', fragment: '').toString();
  }

  List<String> _cookieArgs() {
    final browser = settings().cookieBrowser;
    if (browser == null || browser.isEmpty || browser == 'none')
      return const [];
    return ['--cookies-from-browser', browser];
  }

  Future<Directory> _workDirectory() async {
    final directory = Directory(
      p.join(
        rootDirectory.path,
        'media_import',
        DateTime.now().millisecondsSinceEpoch.toString(),
      ),
    );
    await directory.create(recursive: true);
    return directory;
  }

  File? _findMediaFile(Directory directory) {
    final candidates = directory.listSync().whereType<File>().where((file) {
      final name = p.basename(file.path);
      return !name.endsWith('.part') &&
          !name.endsWith('.json') &&
          !name.endsWith('.wav') &&
          !name.endsWith('.md');
    }).toList()..sort((a, b) => b.lengthSync().compareTo(a.lengthSync()));
    return candidates.isEmpty ? null : candidates.first;
  }

  /// Extracts 16 kHz mono PCM while reporting progress. ffmpeg's `-progress`
  /// stream reports microseconds, which is converted to a percentage when the
  /// total duration is known (URL imports) or to elapsed seconds otherwise.
  Future<void> _extractAudio({
    required String ffmpeg,
    required File input,
    required File wav,
    required Duration? totalDuration,
    CancellationToken? cancellationToken,
    void Function(MediaProgress progress)? onProgress,
  }) async {
    final totalUs = (totalDuration?.inMicroseconds ?? 0);
    await _run(
      ffmpeg,
      [
        '-y',
        '-progress',
        'pipe:1',
        '-nostats',
        '-i',
        input.path,
        '-ar',
        '16000',
        '-ac',
        '1',
        '-c:a',
        'pcm_s16le',
        wav.path,
      ],
      onProgress: (line) {
        final match = RegExp(
          r'out_time_(?:us|ms)=(\d+)',
        ).firstMatch(line);
        if (match == null) return;
        final us = int.tryParse(match.group(1)!) ?? 0;
        if (totalUs > 0) {
          final fraction = (us / totalUs).clamp(0.0, 1.0);
          onProgress?.call(
            MediaProgress(
              stage: 'extract',
              message:
                  '正在提取音频… ${(fraction * 100).toStringAsFixed(0)}%',
              fraction: fraction,
            ),
          );
        } else {
          onProgress?.call(
            MediaProgress(
              stage: 'extract',
              message: '正在提取音频… ${(us / 1000000).toStringAsFixed(0)}s',
            ),
          );
        }
      },
      cancellationToken: cancellationToken,
    );
  }

  Future<void> _run(
    String executable,
    List<String> args, {
    void Function(String line)? onProgress,
    CancellationToken? cancellationToken,
  }) async {
    final env = Map<String, String>.from(Platform.environment);
    if (p.basename(executable).startsWith('whisper')) {
      env['DYLD_LIBRARY_PATH'] = p.dirname(executable);
    }
    final process = await Process.start(
      executable,
      args,
      workingDirectory: p.dirname(executable),
      environment: env,
    );
    AppLogger.instance.debug(
      'media-process',
      'Started ${p.basename(executable)}',
      data: {'argCount': args.length},
    );
    _activeProcess = process;
    final stdout = StringBuffer();
    final stderr = StringBuffer();
    process.stdout.transform(utf8.decoder).listen((chunk) {
      stdout.write(chunk);
      for (final line in chunk.split('\n')) {
        if (line.trim().isNotEmpty) onProgress?.call(line);
      }
    });
    process.stderr.transform(utf8.decoder).listen((chunk) {
      stderr.write(chunk);
      for (final line in chunk.split('\n')) {
        if (line.trim().isNotEmpty) onProgress?.call(line);
      }
    });
    final code = await process.exitCode;
    _activeProcess = null;
    cancellationToken?.throwIfCancelled();
    if (code != 0) {
      final tail = stderr.toString().trim();
      AppLogger.instance.warn(
        'media-process',
        '${p.basename(executable)} exited with $code',
        data: {'stderr': TextTools.truncate(tail, 2000)},
      );
      throw StateError('命令执行失败（$code）：${TextTools.truncate(tail, 800)}');
    }
    AppLogger.instance.debug(
      'media-process',
      'Finished ${p.basename(executable)}',
    );
  }

  Future<Transcript> _transcribe({
    required String whisper,
    required File model,
    required File wav,
    required String language,
    Duration? totalDuration,
    CancellationToken? cancellationToken,
    void Function(MediaProgress progress)? onProgress,
  }) async {
    if (!model.existsSync()) throw StateError('Whisper 模型不存在');
    final prefix = p.join(p.dirname(wav.path), 'whisper_out');
    final args = [
      '-m',
      model.path,
      '-f',
      wav.path,
      '-oj',
      '-of',
      prefix,
      '-pp',
      '-np',
      '-l',
      language,
      if (!settings().mediaGpu) '-ng',
    ];

    Future<int> runOnce({required bool noGpu}) async {
      final actualArgs = [...args];
      if (noGpu) {
        if (!actualArgs.contains('-ng')) actualArgs.add('-ng');
      }
      final env = Map<String, String>.from(Platform.environment)
        ..['DYLD_LIBRARY_PATH'] = p.dirname(whisper);
      final process = await Process.start(
        whisper,
        actualArgs,
        workingDirectory: p.dirname(whisper),
        environment: env,
      );
      AppLogger.instance.info(
        'media',
        'Whisper process started',
        data: {
          'model': p.basename(model.path),
          'language': language,
          'noGpu': noGpu,
        },
      );
      _activeProcess = process;
      final stderr = StringBuffer();
      process.stdout.listen((_) {});
      process.stderr.transform(utf8.decoder).listen((chunk) {
        stderr.write(chunk);
        final match = RegExp(
          r'\[(\d+):(\d+):(\d+)\.\d+\s*-->',
        ).firstMatch(chunk);
        if (match != null &&
            totalDuration != null &&
            totalDuration.inSeconds > 0) {
          final seconds =
              int.parse(match.group(1)!) * 3600 +
              int.parse(match.group(2)!) * 60 +
              int.parse(match.group(3)!);
          onProgress?.call(
            MediaProgress(
              stage: 'transcribe',
              message:
                  '正在本地转录… ${(seconds / totalDuration.inSeconds * 100).toStringAsFixed(0)}%',
              fraction: (seconds / totalDuration.inSeconds).clamp(0, 1),
            ),
          );
        } else {
          final pct = RegExp(r'progress\s*=\s*(\d+)%').firstMatch(chunk);
          if (pct != null) {
            onProgress?.call(
              MediaProgress(
                stage: 'transcribe',
                message: '正在本地转录… ${pct.group(1)}%',
                fraction: (int.parse(pct.group(1)!) / 100).clamp(0, 1),
              ),
            );
          }
        }
      });
      final code = await process.exitCode;
      _activeProcess = null;
      cancellationToken?.throwIfCancelled();
      if (code != 0) {
        AppLogger.instance.warn(
          'media',
          'Whisper exited with $code',
          data: {
            'noGpu': noGpu,
            'stderr': TextTools.truncate(stderr.toString(), 2000),
          },
        );
        throw StateError(
          'whisper.cpp 退出码 $code：${TextTools.truncate(stderr.toString(), 600)}',
        );
      }
      AppLogger.instance.info(
        'media',
        'Whisper process finished',
        data: {'noGpu': noGpu},
      );
      return code;
    }

    try {
      await runOnce(noGpu: !settings().mediaGpu);
    } catch (error) {
      if (settings().mediaGpu) {
        AppLogger.instance.warn(
          'media',
          'GPU transcription failed; falling back to CPU',
          error: error,
        );
        onProgress?.call(
          const MediaProgress(
            stage: 'transcribe',
            message: 'GPU 转录失败，正在回退 CPU…',
          ),
        );
        await runOnce(noGpu: true);
      } else {
        rethrow;
      }
    }

    final jsonFile = File('$prefix.json');
    if (!jsonFile.existsSync()) {
      throw StateError('whisper.cpp 未生成转录结果');
    }
    final json = jsonDecode(await jsonFile.readAsString());
    return _parseTranscript(json, fallbackDuration: totalDuration);
  }

  Transcript _parseTranscript(Object? json, {Duration? fallbackDuration}) {
    final map = json is Map ? json : const {};
    final segments = <TranscriptSegment>[];
    final raw = map['transcription'] ?? map['segments'];
    if (raw is List) {
      for (final item in raw) {
        if (item is! Map) continue;
        final offsets = item['offsets'];
        final timestamps = item['timestamps'];
        int startMs = 0;
        int endMs = 0;
        if (offsets is Map) {
          startMs = (offsets['from'] as num?)?.toInt() ?? 0;
          endMs = (offsets['to'] as num?)?.toInt() ?? startMs;
        } else if (timestamps is Map) {
          startMs = _timestampToMs(timestamps['from']?.toString());
          endMs = _timestampToMs(timestamps['to']?.toString());
        } else {
          startMs = (((item['start'] as num?)?.toDouble() ?? 0) * 1000).round();
          endMs = (((item['end'] as num?)?.toDouble() ?? 0) * 1000).round();
        }
        final text = (item['text'] ?? '').toString().trim();
        if (text.isEmpty) continue;
        segments.add(
          TranscriptSegment(startMs: startMs, endMs: endMs, text: text),
        );
      }
    }
    final text = segments.isNotEmpty
        ? segments.map((s) => s.text).join('\n')
        : (map['text'] ?? '').toString();
    return Transcript(
      segments: segments,
      text: text,
      durationMs: segments.isEmpty
          ? fallbackDuration?.inMilliseconds
          : segments.last.endMs,
    );
  }

  int _timestampToMs(String? value) {
    if (value == null) return 0;
    final match = RegExp(r'(\d+):(\d+):(\d+)[,.](\d+)').firstMatch(value);
    if (match == null) return 0;
    return int.parse(match.group(1)!) * 3600000 +
        int.parse(match.group(2)!) * 60000 +
        int.parse(match.group(3)!) * 1000 +
        int.parse(match.group(4)!.padRight(3, '0').substring(0, 3));
  }

  Future<String> _format({
    required Transcript transcript,
    required String title,
    required String? url,
    required String mode,
    required bool timestamps,
    Duration? duration,
    String? sourceLabel,
    String? engineLabel,
    String? language,
    CancellationToken? cancellationToken,
  }) async {
    final raw = timestamps
        ? transcript.segments
              .map(
                (segment) =>
                    '[${_formatTime(segment.startMs)}] ${segment.text}',
              )
              .join('\n')
        : transcript.text;
    final normalized = MediaFormatModes.normalize(mode);
    final client = aiClient();
    final hasSpeech = hasMeaningfulSpeech(transcript.text);
    final noteLanguage = mediaPromptLanguage(settings().locale);
    var body = '';
    if (!hasSpeech) {
      body = '未识别到有效语音。';
    } else if (normalized == MediaFormatModes.verbatim) {
      // 逐字稿 is the raw transcript, byte for byte (apart from the outer trim).
      body = raw;
    } else if (client == null) {
      // Without an AI service both rewriting modes degrade to the local
      // paragraph pass. 平衡 still never changes a character in that case.
      body = balanceTranscriptParagraphs(raw);
    } else {
      body = await _formatWithModel(
        client: client,
        raw: raw,
        title: title,
        mode: normalized,
        language: noteLanguage,
        cancellationToken: cancellationToken,
      );
    }
    body = body.trim();
    if (body.isEmpty) body = raw.trim();
    if (normalized != MediaFormatModes.verbatim) {
      body = demoteMarkdownHeadings(body);
    }

    // All three modes share one summary prompt. The body mode only decides how
    // the transcript is prepared, not whether the note gets an AI summary.
    var summary = '';
    if (!hasSpeech) {
      summary = '未识别到有效语音。';
    } else if (client != null) {
      summary = await _summarizeWithModel(
        client: client,
        transcript: transcript.text,
        title: title,
        language: noteLanguage,
        cancellationToken: cancellationToken,
      );
    }
    if (summary.trim().isEmpty) {
      summary = localTranscriptSummary(transcript.text, maxChars: 260);
    }
    return buildMediaNoteContent(
      title: title,
      source: sourceLabel ?? url ?? '本地文件',
      durationLabel: duration == null ? '未知' : _formatDuration(duration),
      engineLabel:
          engineLabel ??
          tools.tools[MediaTool.whisper]?.version ??
          'whisper.cpp',
      languageLabel: language == null
          ? null
          : transcriptionLanguageLabel(language),
      summary: summary,
      body: body,
    );
  }

  Future<String> _summarizeWithModel({
    required AiClient client,
    required String transcript,
    required String title,
    required String language,
    CancellationToken? cancellationToken,
  }) async {
    if (transcript.trim().isEmpty) return '';
    final prompt = mediaSummaryPrompt(
      title: title,
      language: language,
      transcript: TextTools.truncate(transcript, 6000),
    );
    try {
      final response = await client.complete(
        AiRequest(
          model: client.config.fastModel ?? client.config.defaultModel,
          messages: [AiMessage(role: AiRole.user, content: prompt)],
          temperature: 0.2,
          // 260 Chinese characters need well over the old 240-token ceiling,
          // especially when a provider counts reasoning against the budget.
          maxOutputTokens: 800,
        ),
        cancellationToken: cancellationToken,
      );
      var text = response.text.trim();
      text = text.replaceFirst(
        RegExp(r'^#+\s*摘要\s*', caseSensitive: false),
        '',
      );
      text = text.replaceFirst(RegExp(r'^(摘要|总结)[：:]\s*'), '');
      text = text.replaceAll(RegExp(r'^#+\s*'), '').trim();
      text = text.replaceAll(RegExp(r'^[“"”]|[“"”]$'), '').trim();
      return TextTools.truncate(text, 260);
    } on OperationCancelledException {
      rethrow;
    } catch (error) {
      AppLogger.instance.warn(
        'media',
        'Summary generation failed',
        error: error,
      );
      return '';
    }
  }

  Future<String> _formatWithModel({
    required AiClient client,
    required String raw,
    required String title,
    required String mode,
    required String language,
    CancellationToken? cancellationToken,
  }) async {
    const chunkSize = 7000;
    final chunks = <String>[];
    var cursor = 0;
    while (cursor < raw.length) {
      var end = (cursor + chunkSize).clamp(0, raw.length);
      if (end < raw.length) {
        final newline = raw.lastIndexOf('\n', end);
        if (newline > cursor + 2000) end = newline;
      }
      chunks.add(raw.substring(cursor, end));
      cursor = end;
    }
    final isBalanced = mode == MediaFormatModes.balanced;
    final outputs = <String>[];
    for (var i = 0; i < chunks.length && i < 12; i++) {
      cancellationToken?.throwIfCancelled();
      final prompt = isBalanced
          ? balancedMediaBodyPrompt(
              title: title,
              language: language,
              chunk: chunks[i],
              index: i + 1,
              total: chunks.length,
            )
          : smartMediaBodyPrompt(
              title: title,
              language: language,
              chunk: chunks[i],
              index: i + 1,
              total: chunks.length,
            );
      try {
        final response = await client.complete(
          AiRequest(
            model: client.config.fastModel ?? client.config.defaultModel,
            messages: [AiMessage(role: AiRole.user, content: prompt)],
            temperature: isBalanced ? 0.2 : 0.3,
            maxOutputTokens: 8192,
          ),
          cancellationToken: cancellationToken,
        );
        final text = response.text.trim();
        if (text.isNotEmpty) {
          outputs.add(text);
        } else {
          outputs.add(
            isBalanced ? balanceTranscriptParagraphs(chunks[i]) : chunks[i],
          );
        }
      } catch (error) {
        AppLogger.instance.warn('media', 'Format chunk failed', error: error);
        outputs.add(
          isBalanced ? balanceTranscriptParagraphs(chunks[i]) : chunks[i],
        );
      }
    }
    return outputs.join('\n\n');
  }

  String _formatTime(int ms) {
    final seconds = ms ~/ 1000;
    final minutes = seconds ~/ 60;
    final remaining = seconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${remaining.toString().padLeft(2, '0')}';
  }

  String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds % 60;
    return '$minutes 分 ${seconds.toString().padLeft(2, '0')} 秒';
  }

  /// Creates a note from an already-finished transcript. Used by macOS live
  /// Speech, where the audio never becomes a file and the raw text is flushed
  /// to a temporary document.
  Future<MediaImportResult> createNoteFromTranscript({
    required String title,
    required String text,
    String sourceLabel = '实时转录',
    String engineLabel = 'macOS Speech',
    NoteSourceType sourceType = NoteSourceType.audio,
    String? tempTranscriptPath,
    Duration? duration,
    String formatMode = MediaFormatModes.smart,
  }) async {
    final transcript = Transcript(
      segments: const [],
      text: text.trim(),
      durationMs: duration?.inMilliseconds,
    );
    final formatted = await _format(
      transcript: transcript,
      title: title,
      url: null,
      sourceLabel: sourceLabel,
      engineLabel: engineLabel,
      mode: formatMode,
      timestamps: false,
      duration: duration,
    );
    final note = await noteService.create(
      title: title,
      content: formatted,
      sourceType: sourceType,
      sourceTitle: sourceLabel,
    );
    try {
      final path = tempTranscriptPath;
      if (path != null && path.isNotEmpty && File(path).existsSync()) {
        await attachmentStore.saveFile(
          noteId: note.id,
          sourcePath: path,
          fileName: 'live-transcript.md',
          mimeType: 'text/markdown',
        );
      } else {
        final work = await _workDirectory();
        final file = File(p.join(work.path, 'live-transcript.md'));
        await file.writeAsString(transcript.text, flush: true);
        await attachmentStore.saveFile(
          noteId: note.id,
          sourcePath: file.path,
          fileName: 'live-transcript.md',
          mimeType: 'text/markdown',
        );
      }
    } catch (error) {
      AppLogger.instance.warn(
        'media',
        'Failed to attach live transcript',
        error: error,
      );
    }
    events.publish(
      DomainEvent(
        type: 'media.imported',
        payload: {
          'noteId': note.id,
          'title': note.title,
          'source': 'live-speech',
          'durationMs': duration?.inMilliseconds,
        },
      ),
    );
    return MediaImportResult(
      noteId: note.id,
      title: note.title,
      transcript: transcript,
      duration: duration,
    );
  }

  Future<void> cancel() async {
    _activeProcess?.kill();
    _activeProcess = null;
    // Model downloads are HTTP streams, not child processes; cancel them too so
    // the dialog closes immediately instead of looking frozen.
    tools.cancelModelDownload();
  }
}
