// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' hide Text;

import '../../domain/transcription_language.dart';
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';
import '../theme/app_palette.dart';

typedef InlinePanelCall =
    Future<Object?> Function(String method, Map<String, Object?> arguments);

/// Windows and Linux keep quick actions inside the main window. The secondary
/// popover window shares its platform thread with the main window, so Windows
/// keeps the main window as the thread's active window and never gives the
/// popover keyboard focus. A dialog inside the main window has no such problem.
class _PanelDialogFrame extends StatelessWidget {
  const _PanelDialogFrame({
    required this.icon,
    required this.title,
    required this.child,
    required this.onClose,
  });

  final IconData icon;
  final String title;
  final Widget child;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Dialog(
      backgroundColor: palette.surfaceElevated,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: palette.brandSoft,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(icon, size: 17, color: palette.brandStrong),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: palette.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: onClose,
                    icon: Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

class _LanguagePicker extends StatelessWidget {
  const _LanguagePicker({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final normalized = normalizeTranscriptionLanguage(value);
    return DropdownButtonFormField<String>(
      key: ValueKey(normalized),
      initialValue: normalized,
      isExpanded: true,
      menuMaxHeight: 280,
      decoration: InputDecoration(
        labelText: context.tr('识别语言'),
        isDense: true,
        prefixIcon: const Icon(Icons.translate_rounded, size: 18),
      ),
      items: [
        for (final language in transcriptionLanguages)
          DropdownMenuItem(value: language.code, child: Text(language.label)),
      ],
      onChanged: (value) {
        if (value != null) onChanged(value);
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Media import
// ---------------------------------------------------------------------------

Future<bool> showMediaImportDialog(
  BuildContext context, {
  required InlinePanelCall onCall,
  required String defaultLanguage,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (_) =>
        _MediaImportDialog(onCall: onCall, defaultLanguage: defaultLanguage),
  );
  return result ?? false;
}

class _MediaImportDialog extends StatefulWidget {
  const _MediaImportDialog({
    required this.onCall,
    required this.defaultLanguage,
  });

  final InlinePanelCall onCall;
  final String defaultLanguage;

  @override
  State<_MediaImportDialog> createState() => _MediaImportDialogState();
}

class _MediaImportDialogState extends State<_MediaImportDialog> {
  final TextEditingController _url = TextEditingController();
  final TextEditingController _title = TextEditingController();
  String? _path;
  bool _starting = false;
  String? _error;
  String? _language;

  String get _defaultLanguage =>
      normalizeTranscriptionLanguage(widget.defaultLanguage);

  @override
  void dispose() {
    _url.dispose();
    _title.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: [
        'mp4',
        'mov',
        'mkv',
        'webm',
        'avi',
        'mp3',
        'm4a',
        'wav',
        'aac',
        'flac',
        'ogg',
      ],
    );
    final path = picked?.path;
    if (path == null) return;
    setState(() {
      _path = path;
      _url.clear();
      _error = null;
    });
  }

  Future<void> _start() async {
    if (_starting) return;
    if (_path == null && _url.text.trim().isEmpty) {
      setState(() => _error = '选择文件或粘贴链接');
      return;
    }
    setState(() {
      _starting = true;
      _error = null;
    });
    final result = await widget.onCall('media.start', {
      'path': _path ?? '',
      'url': _path == null ? _url.text.trim() : '',
      'title': _title.text.trim(),
      'language': _language ?? _defaultLanguage,
    });
    if (!mounted) return;
    if (result is Map && result['ok'] == true) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _starting = false;
      _error = result is Map
          ? (result['error']?.toString() ?? '无法开始转换')
          : '无法开始转换';
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return _PanelDialogFrame(
      icon: Icons.movie_creation_outlined,
      title: '音视频转笔记',
      onClose: () => Navigator.of(context).maybePop(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _url,
            enabled: _path == null,
            decoration: InputDecoration(
              labelText: context.tr('视频/音频链接'),
              hintText: context.tr('粘贴链接，支持 yt-dlp 可解析的站点'),
              prefixIcon: const Icon(Icons.link_rounded, size: 18),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: _pickFile,
                icon: const Icon(Icons.folder_open_rounded, size: 16),
                label: const Text('选择文件'),
              ),
              const SizedBox(width: 10),
              if (_path != null)
                Expanded(
                  child: Text(
                    _path!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                )
              else
                Text(
                  '支持常见音视频格式',
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
                ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _title,
            decoration: InputDecoration(
              labelText: context.tr('笔记标题（可选）'),
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          _LanguagePicker(
            value: _language ?? _defaultLanguage,
            onChanged: (value) => setState(() => _language = value),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(color: palette.danger, fontSize: 12),
            ),
          ],
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _starting ? null : _start,
            icon: _starting
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.play_arrow_rounded, size: 18),
            label: const Text('开始转换'),
          ),
          const SizedBox(height: 8),
          Text(
            '转换在后台进行，完成后会发送系统通知。',
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Recording
// ---------------------------------------------------------------------------

Future<bool> showRecordingDialog(
  BuildContext context, {
  required InlinePanelCall onCall,
  required String defaultLanguage,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        _RecordingDialog(onCall: onCall, defaultLanguage: defaultLanguage),
  );
  return result ?? false;
}

class _RecordingDialog extends StatefulWidget {
  const _RecordingDialog({required this.onCall, required this.defaultLanguage});

  final InlinePanelCall onCall;
  final String defaultLanguage;

  @override
  State<_RecordingDialog> createState() => _RecordingDialogState();
}

class _RecordingDialogState extends State<_RecordingDialog> {
  late String _language = normalizeTranscriptionLanguage(
    widget.defaultLanguage,
  );
  Map<String, Object?> _recording = const {};
  Timer? _timer;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final result = await widget.onCall('snapshot', const {});
    if (!mounted || result is! Map) return;
    final recording = result['recording'];
    if (recording is Map) {
      setState(() {
        _recording = recording.map(
          (key, value) => MapEntry(key.toString(), value),
        );
      });
    }
  }

  Future<void> _run(String method, Map<String, Object?> arguments) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await widget.onCall(method, arguments);
    if (!mounted) return;
    if (result is Map && result['ok'] == false) {
      setState(() => _error = result['error']?.toString() ?? '操作失败');
    }
    setState(() => _busy = false);
    await _refresh();
  }

  Future<void> _start() async {
    await _run('recording.start', {'language': _language});
  }

  Future<void> _finish() async {
    final method = _phase == 'paused' || _phase == 'recording'
        ? 'recording.stop'
        : 'recording.cancel';
    await _run(method, const {});
    if (mounted) Navigator.of(context).pop(true);
  }

  String get _phase => _recording['phase']?.toString() ?? 'idle';

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final active = _phase == 'recording' || _phase == 'paused';
    final paused = _phase == 'paused';
    final processing = _phase == 'processing' || _phase == 'stopping';
    final elapsed = Duration(
      milliseconds: (_recording['elapsedMs'] as num?)?.toInt() ?? 0,
    );
    final error = _recording['error']?.toString();
    return _PanelDialogFrame(
      icon: Icons.mic_none_rounded,
      title: '录音转笔记',
      onClose: () => Navigator.of(context).maybePop(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!active && !processing)
            _LanguagePicker(
              value: _language,
              onChanged: (value) => setState(() => _language = value),
            ),
          if (active) ...[
            Text(
              _formatDuration(elapsed),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.displaySmall?.copyWith(
                fontWeight: FontWeight.w300,
                color: palette.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _recording['status']?.toString() ?? (paused ? '已暂停' : '录音中'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: paused ? palette.textTertiary : palette.danger,
              ),
            ),
          ],
          if (processing) ...[
            const LinearProgressIndicator(minHeight: 3),
            const SizedBox(height: 10),
            Text(
              '录音已保存，正在转写并生成笔记…',
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
            ),
          ],
          if (error != null && error.trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              error,
              textAlign: TextAlign.center,
              style: TextStyle(color: palette.danger, fontSize: 12),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: TextStyle(color: palette.danger, fontSize: 12),
            ),
          ],
          const SizedBox(height: 16),
          if (!active && !processing)
            FilledButton.icon(
              onPressed: _busy ? null : _start,
              icon: const Icon(Icons.mic_rounded, size: 18),
              label: const Text('开始录音'),
            )
          else if (active) ...[
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _run(
                            paused ? 'recording.resume' : 'recording.pause',
                            const {},
                          ),
                    icon: Icon(
                      paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                      size: 18,
                    ),
                    label: Text(paused ? '继续' : '暂停'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _finish,
                    icon: const Icon(Icons.stop_rounded, size: 18),
                    label: const Text('停止并转写'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

String _formatDuration(Duration duration) {
  final minutes = duration.inMinutes.toString().padLeft(2, '0');
  final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
  final hours = duration.inHours;
  return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
}
