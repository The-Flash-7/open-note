// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Text;
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../app/app_scope.dart';
import '../../app/app_state.dart';
import '../../core/cancellation.dart';
import '../../core/logger.dart';
import '../../domain/media_format_mode.dart';
import '../../domain/transcription_language.dart';
import '../../services/media/media_import_service.dart';
import '../../services/media/media_tool_manager.dart';
import '../../services/media/whisper_cuda.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';

Future<void> showMediaImportWizard(BuildContext context, {String? initialUrl}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => MediaImportDialog(initialUrl: initialUrl),
  );
}

class MediaImportDialog extends StatefulWidget {
  const MediaImportDialog({super.key, this.initialUrl});
  final String? initialUrl;

  @override
  State<MediaImportDialog> createState() => _MediaImportDialogState();
}

class _MediaImportDialogState extends State<MediaImportDialog> {
  final TextEditingController _url = TextEditingController();
  final TextEditingController _titleController = TextEditingController();
  final CancellationToken _cancel = CancellationToken();
  int _step = 0;
  String? _localPath;
  MediaProbe? _probe;
  MediaImportResult? _result;
  String? _error;
  bool _probing = false;
  bool _checkingTools = true;
  bool _installingTools = false;
  bool _processing = false;
  MediaProgress? _progress;
  double? _progressValue;
  Map<MediaTool, MediaToolInfo> _tools = {};
  NvidiaGpu? _nvidia;
  bool _whisperUpdate = false;
  String? _bundledWhisperVersion;
  Timer? _progressThrottle;
  MediaProgress? _pendingProgress;
  String _modelTier = 'base';
  String _formatMode = MediaFormatModes.balanced;
  String _language = defaultTranscriptionLanguage;
  bool _languageLoaded = false;
  bool _timestamps = true;
  String _title = '';
  final List<String> _log = [];
  final ScrollController _logScroll = ScrollController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_languageLoaded) return;
    _languageLoaded = true;
    final settings = AppScope.servicesOf(context).settings.settings;
    // The wizard's controls are per-import overrides, so they start from the
    // saved 音视频导入 preferences instead of resetting to hard-coded defaults.
    _language = normalizeTranscriptionLanguage(settings.transcriptionLanguage);
    _modelTier = settings.mediaModel;
    _formatMode = MediaFormatModes.normalize(settings.mediaFormatMode);
    _timestamps = settings.mediaTimestamps;
  }

  @override
  void initState() {
    super.initState();
    _url.text = widget.initialUrl ?? '';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshTools();
      if (kDebugMode) {
        final devFile = Platform.environment['OPENNOTE_DEV_MEDIA_FILE'];
        if (devFile != null && devFile.isNotEmpty) {
          _localPath = devFile;
          _title = p.basenameWithoutExtension(devFile);
          _titleController.text = _title;
          _step = 1;
          if (Platform.environment['OPENNOTE_DEV_MEDIA_VERBATIM'] == '1') {
            _formatMode = 'verbatim';
          }
          setState(() {});
          if (Platform.environment['OPENNOTE_DEV_MEDIA_START'] == '1') {
            Future<void>.delayed(const Duration(seconds: 2), _start);
          }
          return;
        }
      }
      if (widget.initialUrl != null && widget.initialUrl!.isNotEmpty) {
        _probeUrl();
      }
    });
  }

  @override
  void dispose() {
    _progressThrottle?.cancel();
    _url.dispose();
    _titleController.dispose();
    _logScroll.dispose();
    super.dispose();
  }

  AppState get _appState => AppScope.stateOf(context);

  Future<void> _refreshTools({bool force = false}) async {
    if (mounted) setState(() => _checkingTools = true);
    try {
      final tools = await AppScope.servicesOf(
        context,
      ).mediaTools.detect(force: force);
      final mediaTools = AppScope.servicesOf(context).mediaTools;
      final nvidia = Platform.isWindows
          ? await WhisperCuda.detectGpu()
          : null;
      if (!mounted) return;
      setState(() {
        _tools = tools;
        _nvidia = nvidia;
        _whisperUpdate = mediaTools.whisperUpdateAvailable;
        _bundledWhisperVersion = mediaTools.bundledWhisperVersion;
      });
    } finally {
      if (mounted) setState(() => _checkingTools = false);
    }
  }

  Future<void> _pasteUrl() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text != null && text.isNotEmpty) {
      _url.text = text;
      await _probeUrl();
    }
  }

  Future<void> _probeUrl() async {
    final url = _url.text.trim();
    if (url.isEmpty) return;
    setState(() {
      _probing = true;
      _error = null;
    });
    try {
      final probe = await AppScope.servicesOf(context).mediaImport.probe(url);
      if (!mounted) return;
      setState(() {
        _probe = probe;
        _localPath = null;
        _title = probe.title;
        _titleController.text = probe.title;
        _step = 1;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '识别失败：$error';
      });
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  Future<void> _pickLocal() async {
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
      _localPath = path;
      _probe = null;
      _title = p.basenameWithoutExtension(path);
      _titleController.text = _title;
      _step = 1;
      _error = null;
    });
  }

  Future<void> _installMissing() async {
    setState(() => _installingTools = true);
    try {
      await AppScope.servicesOf(context).mediaTools.ensureAll(
        onProgress: (progress) {
          if (mounted) {
            setState(() {
              _progress = progress;
              _progressValue = progress.fraction;
            });
          }
        },
      );
      await _refreshTools();
    } catch (error, stack) {
      AppLogger.instance.error(
        'media-import',
        'Tool installation failed',
        error: error,
        stackTrace: stack,
      );
      if (mounted) setState(() => _error = '工具安装失败：$error');
    } finally {
      if (mounted) {
        setState(() {
          _installingTools = false;
          _progress = null;
          _progressValue = null;
        });
      }
    }
  }

  Future<void> _installCudaFromFile() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    final path = picked?.path;
    if (path == null) return;
    final tools = AppScope.servicesOf(context).mediaTools;
    setState(() {
      _installingTools = true;
      _error = null;
    });
    try {
      await tools.installCudaPackFromFile(
        File(path),
        onProgress: (progress) {
          if (mounted) {
            setState(() {
              _progress = progress;
              _progressValue = progress.fraction;
            });
          }
        },
      );
      await _refreshTools(force: true);
    } catch (error, stack) {
      AppLogger.instance.error(
        'media-import',
        'CUDA pack install from file failed',
        error: error,
        stackTrace: stack,
      );
      if (mounted) setState(() => _error = 'CUDA 加速包安装失败：$error');
    } finally {
      if (mounted) {
        setState(() {
          _installingTools = false;
          _progress = null;
          _progressValue = null;
        });
      }
    }
  }

  Future<void> _toggleCuda({required bool install}) async {
    final tools = AppScope.servicesOf(context).mediaTools;
    setState(() {
      _installingTools = true;
      _error = null;
    });
    try {
      if (install) {
        await tools.installCudaPack(
          onProgress: (progress) {
            if (mounted) {
              setState(() {
                _progress = progress;
                _progressValue = progress.fraction;
              });
            }
          },
        );
      } else {
        await tools.removeCudaPack();
      }
      await _refreshTools(force: true);
    } catch (error, stack) {
      AppLogger.instance.error(
        'media-import',
        'CUDA pack change failed',
        error: error,
        stackTrace: stack,
      );
      if (mounted) setState(() => _error = 'CUDA 加速包操作失败：$error');
    } finally {
      if (mounted) {
        setState(() {
          _installingTools = false;
          _progress = null;
          _progressValue = null;
        });
      }
    }
  }

  String _versionLabel(String? raw) {
    if (raw == null) return '未知';
    final match = RegExp(r'(\d+\.\d+\.\d+)').firstMatch(raw);
    return match?.group(1) ?? raw;
  }

  Future<void> _updateBundledWhisper() async {
    final tools = AppScope.servicesOf(context).mediaTools;
    setState(() {
      _installingTools = true;
      _error = null;
    });
    try {
      await tools.install(
        MediaTool.whisper,
        onProgress: (progress) {
          if (mounted) {
            setState(() {
              _progress = progress;
              _progressValue = progress.fraction;
            });
          }
        },
      );
      await _refreshTools(force: true);
    } catch (error, stack) {
      AppLogger.instance.error(
        'media-import',
        'Bundled whisper update failed',
        error: error,
        stackTrace: stack,
      );
      if (mounted) setState(() => _error = 'whisper.cpp 更新失败：$error');
    } finally {
      if (mounted) {
        setState(() {
          _installingTools = false;
          _progress = null;
          _progressValue = null;
        });
      }
    }
  }

  Future<void> _importModelFromFile() async {
    final picked = await FilePicker.pickFile(type: FileType.any);
    final path = picked?.path;
    if (path == null) return;
    final tools = AppScope.servicesOf(context).mediaTools;
    setState(() {
      _installingTools = true;
      _error = null;
    });
    try {
      await tools.importModelFile(
        File(path),
        _modelTier,
        onProgress: (progress) {
          if (mounted) {
            setState(() {
              _progress = progress;
              _progressValue = progress.fraction;
            });
          }
        },
      );
      if (mounted) {
        setState(() => _log.add('已导入 ${_modelTier} 模型'));
      }
    } catch (error, stack) {
      AppLogger.instance.error(
        'media-import',
        'Model import failed',
        error: error,
        stackTrace: stack,
      );
      if (mounted) setState(() => _error = '模型导入失败：$error');
    } finally {
      if (mounted) {
        setState(() {
          _installingTools = false;
          _progress = null;
          _progressValue = null;
        });
      }
    }
  }

  Future<void> _start() async {
    final services = AppScope.servicesOf(context);
    setState(() {
      _step = 2;
      _processing = true;
      _error = null;
      _log.clear();
      _progress = null;
      _progressValue = null;
    });
    try {
      final result = _localPath != null
          ? await services.mediaImport.importFile(
              _localPath!,
              titleOverride: _title.trim().isEmpty ? null : _title.trim(),
              formatMode: _formatMode,
              modelTier: _modelTier,
              timestamps: _timestamps,
              language: _language,
              cancellationToken: _cancel,
              onProgress: _onProgress,
            )
          : await services.mediaImport.importUrl(
              _url.text.trim(),
              titleOverride: _title.trim().isEmpty ? null : _title.trim(),
              formatMode: _formatMode,
              modelTier: _modelTier,
              timestamps: _timestamps,
              language: _language,
              cancellationToken: _cancel,
              onProgress: _onProgress,
            );
      if (!mounted) return;
      setState(() {
        _result = result;
        _processing = false;
        _step = 3;
      });
    } catch (error, stack) {
      AppLogger.instance.error(
        'media-import',
        'Import failed',
        error: error,
        stackTrace: stack,
        data: {
          'source': _localPath != null ? 'file' : 'url',
          'model': _modelTier,
          'mode': _formatMode,
          'canceled': _cancel.isCancelled,
        },
      );
      if (!mounted) return;
      setState(() {
        _error = _cancel.isCancelled ? '已取消' : '$error';
        _processing = false;
      });
    }
  }

  void _onProgress(MediaProgress progress) {
    if (!mounted) return;
    _pendingProgress = progress;
    // A 1.5 GB model at high speed can emit thousands of progress events per
    // second; repainting the whole dialog for each one starves the UI thread.
    _progressThrottle ??= Timer(const Duration(milliseconds: 80), () {
      _progressThrottle = null;
      final next = _pendingProgress;
      _pendingProgress = null;
      if (!mounted || next == null) return;
      setState(() {
        _progress = next;
        _progressValue = next.fraction;
        if (_log.isEmpty || _log.last != next.message) {
          _log.add(next.message);
          if (_log.length > 40) _log.removeAt(0);
        }
      });
      _scheduleLogScroll();
    });
  }

  /// Keep the newest line visible when the log overflows. Jumping (rather than
  /// animating) keeps up with whisper's frequent percentage updates.
  void _scheduleLogScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_logScroll.hasClients) return;
      _logScroll.jumpTo(_logScroll.position.maxScrollExtent);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.all(28),
      child: SizedBox(
        width: 780,
        height: 650,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(context),
            Divider(height: 1, color: context.palette.border),
            Expanded(child: _buildBody(context)),
            if (_step != 2) _buildFooter(context),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 16, 16),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: palette.brandSoft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.movie_filter_outlined,
              size: 21,
              color: palette.brandStrong,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '音视频转笔记',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                Text(
                  '本地下载 · 本地转录 · AI 结构化整理',
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
                ),
              ],
            ),
          ),
          _StepDot(index: 0, label: '来源', active: _step >= 0),
          _StepLine(palette: palette),
          _StepDot(index: 1, label: '确认', active: _step >= 1),
          _StepLine(palette: palette),
          _StepDot(index: 2, label: '完成', active: _step >= 3),
          const SizedBox(width: 8),
          IconButton(
            onPressed: _processing
                ? () {
                    _cancel.cancel('用户关闭');
                    AppScope.servicesOf(context).mediaImport.cancel();
                    Navigator.of(context).pop();
                  }
                : () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded, size: 18),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    return switch (_step) {
      0 => _buildSourceStep(context),
      1 => _buildConfirmStep(context),
      2 => _buildProgressStep(context),
      _ => _buildDoneStep(context),
    };
  }

  Widget _buildSourceStep(BuildContext context) {
    final palette = context.palette;
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
      children: [
        Text(
          '从链接导入',
          style: Theme.of(
            context,
          ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        Text(
          '支持大多数视频网站与播客。需要登录的内容可先在设置中选择浏览器 Cookie。',
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: palette.textSecondary),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _url,
                decoration: InputDecoration(
                  hintText: context.tr('粘贴视频 / 播客链接…'),
                  prefixIcon: Icon(Icons.link_rounded, size: 18),
                ),
                onSubmitted: (_) => _probeUrl(),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(onPressed: _pasteUrl, child: const Text('粘贴')),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: _probing ? null : _probeUrl,
              child: Text(_probing ? '识别中…' : '识别链接'),
            ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: TextStyle(color: palette.danger, fontSize: 12)),
        ],
        const SizedBox(height: 22),
        Row(
          children: [
            Expanded(child: Divider(color: palette.border)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                '或',
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
              ),
            ),
            Expanded(child: Divider(color: palette.border)),
          ],
        ),
        const SizedBox(height: 22),
        InkWell(
          onTap: _pickLocal,
          borderRadius: BorderRadius.circular(AppTokens.radiusLG),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 20),
            decoration: BoxDecoration(
              color: palette.surfaceSunken,
              borderRadius: BorderRadius.circular(AppTokens.radiusLG),
              border: Border.all(color: palette.border),
            ),
            child: Column(
              children: [
                Icon(
                  Icons.upload_file_rounded,
                  size: 30,
                  color: palette.brandStrong,
                ),
                const SizedBox(height: 8),
                Text(
                  '选择本地音视频文件',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 3),
                Text(
                  'MP4 / MOV / MKV / MP3 / M4A / WAV…',
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        _buildToolsCard(context),
      ],
    );
  }

  Widget _buildToolsCard(BuildContext context) {
    final palette = context.palette;
    final cudaDownloaded =
        AppScope.servicesOf(context).mediaTools.cudaInstalled;
    final cudaEnabled = _tools[MediaTool.whisper]?.cuda == true;
    final missing = MediaTool.values
        .where((tool) => _tools[tool]?.available != true)
        .toList();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusMD),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.build_circle_outlined,
                size: 16,
                color: palette.textSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                '本地引擎',
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: _checkingTools
                    ? null
                    : () => _refreshTools(force: true),
                icon: _checkingTools
                    ? const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 1.8),
                      )
                    : const Icon(Icons.refresh_rounded, size: 15),
                label: Text(_checkingTools ? '检查中…' : '重新检查'),
              ),
              if (!_checkingTools && missing.isNotEmpty)
                TextButton(
                  onPressed: _installingTools ? null : _installMissing,
                  child: Text(_installingTools ? '安装中…' : '自动安装缺失工具'),
                ),
            ],
          ),
          const SizedBox(height: 6),
          for (final tool in MediaTool.values)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Icon(
                    _tools[tool]?.available == true
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 14,
                    color: _tools[tool]?.available == true
                        ? palette.success
                        : palette.textTertiary,
                  ),
                  const SizedBox(width: 7),
                  SizedBox(
                    width: 100,
                    child: Text(
                      _toolLabel(tool),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      _tools[tool]?.available == true
                          ? (_tools[tool]?.version ?? '已安装')
                          : _checkingTools
                          ? '检测中…'
                          : '未安装',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.textTertiary,
                      ),
                    ),
                  ),
                  if (!_checkingTools && _tools[tool]?.available != true)
                    TextButton(
                      onPressed: _installingTools
                          ? null
                          : () async {
                              setState(() => _installingTools = true);
                              try {
                                await AppScope.servicesOf(context).mediaTools
                                    .install(tool, onProgress: _onProgress);
                                await _refreshTools();
                              } finally {
                                if (mounted) {
                                  setState(() => _installingTools = false);
                                }
                              }
                            },
                      child: const Text('安装'),
                    ),
                ],
              ),
            ),
          if (_whisperUpdate)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Icon(
                    Icons.system_update_alt_rounded,
                    size: 14,
                    color: palette.brandStrong,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      '内置 whisper.cpp ${_bundledWhisperVersion ?? ''} '
                      '可更新（当前 ${_versionLabel(_tools[MediaTool.whisper]?.version)}）',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _installingTools ? null : _updateBundledWhisper,
                    child: const Text('更新'),
                  ),
                ],
              ),
            ),
          if (Platform.isWindows && _nvidia != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Icon(
                    cudaEnabled
                        ? Icons.bolt_rounded
                        : Icons.bolt_outlined,
                    size: 14,
                    color: cudaEnabled
                        ? palette.success
                        : palette.textTertiary,
                  ),
                  const SizedBox(width: 7),
                  const SizedBox(
                    width: 100,
                    child: Text(
                      'CUDA 加速',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      cudaEnabled
                          ? '已启用 · ${_nvidia!.name}'
                          : !_nvidia!.supportsCuda12
                          ? '驱动过旧 · 需 527.41 以上'
                          : cudaDownloaded
                          ? '已下载 · 未启用'
                          : '未下载 · ${_nvidia!.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.textTertiary,
                      ),
                    ),
                  ),
                  if (_nvidia!.supportsCuda12) ...[
                    TextButton(
                      onPressed: _installingTools ? null : _installCudaFromFile,
                      child: const Text('从文件…'),
                    ),
                    TextButton(
                      onPressed: _installingTools
                          ? null
                          : () => _toggleCuda(install: !cudaDownloaded),
                      child: Text(cudaDownloaded ? '移除' : '下载'),
                    ),
                  ],
                ],
              ),
            ),
          if (_installingTools && _progress != null) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(value: _progressValue),
            Text(
              _progress!.message,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
            ),
          ],
          const SizedBox(height: 4),
          Text(
            '加速：${AppScope.servicesOf(context).mediaTools.accelerationHint()} · 转录完全在本地进行',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: palette.textTertiary,
              fontSize: 10,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConfirmStep(BuildContext context) {
    final palette = context.palette;
    final probe = _probe;
    final isLocal = _localPath != null;
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: palette.surfaceSunken,
            borderRadius: BorderRadius.circular(AppTokens.radiusLG),
            border: Border.all(color: palette.border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (probe?.thumbnail != null && !isLocal)
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: CachedNetworkImage(
                    imageUrl: probe!.thumbnail!,
                    width: 150,
                    height: 88,
                    fit: BoxFit.cover,
                    errorWidget: (_, __, ___) => _thumbPlaceholder(palette),
                  ),
                )
              else
                _thumbPlaceholder(palette),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _titleController,
                      onChanged: (value) => _title = value,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      decoration: InputDecoration(
                        hintText: context.tr('笔记标题'),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      [
                        if (isLocal) p.basename(_localPath!) else '链接导入',
                        if (probe?.uploader != null) probe!.uploader!,
                        if (probe?.duration != null)
                          _formatDuration(probe!.duration!),
                        if (probe?.extractor != null) probe!.extractor!,
                      ].join(' · '),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.textTertiary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Text(
          '转录模型',
          style: Theme.of(
            context,
          ).textTheme.labelLarge?.copyWith(color: palette.textSecondary),
        ),
        const SizedBox(height: 8),
        _ChoiceWrap(
          value: _modelTier,
          options: const {
            'tiny': 'Tiny（最快）',
            'base': 'Base（推荐）',
            'small': 'Small（更准）',
            'medium': 'Medium（最准）',
          },
          onChanged: (value) => setState(() => _modelTier = value),
        ),
        Row(
          children: [
            TextButton.icon(
              onPressed: _installingTools ? null : _importModelFromFile,
              icon: const Icon(Icons.file_open_outlined, size: 16),
              label: const Text('从文件导入模型'),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '支持 ggml 模型文件，需与所选模型档位一致',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: palette.textTertiary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          '识别语言',
          style: Theme.of(
            context,
          ).textTheme.labelLarge?.copyWith(color: palette.textSecondary),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          key: ValueKey(_language),
          initialValue: _language,
          isExpanded: true,
          menuMaxHeight: 320,
          decoration: const InputDecoration(
            isDense: true,
            prefixIcon: Icon(Icons.translate_rounded, size: 18),
          ),
          items: [
            for (final language in transcriptionLanguages)
              DropdownMenuItem(
                value: language.code,
                child: Text(language.label),
              ),
          ],
          onChanged: (value) {
            if (value != null) setState(() => _language = value);
          },
        ),
        const SizedBox(height: 16),
        Text(
          '整理强度',
          style: Theme.of(
            context,
          ).textTheme.labelLarge?.copyWith(color: palette.textSecondary),
        ),
        const SizedBox(height: 8),
        _ChoiceWrap(
          value: _formatMode,
          options: const {
            MediaFormatModes.smart: '智能优化',
            MediaFormatModes.balanced: '平衡',
            MediaFormatModes.verbatim: '逐字稿',
          },
          onChanged: (value) => setState(() => _formatMode = value),
        ),
        const SizedBox(height: 10),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('保留时间戳'),
          subtitle: const Text('在正文中标注时间点，便于回看'),
          value: _timestamps,
          onChanged: (value) => setState(() => _timestamps = value),
        ),
        if (AppScope.servicesOf(context).settings.settings.activeProvider ==
            null)
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: palette.accentSoft,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 15,
                  color: palette.warning,
                ),
                const SizedBox(width: 7),
                const Expanded(
                  child: Text(
                    '尚未配置 AI 服务，智能优化和平衡将退化为本地段落切分，摘要为本地摘录。',
                    style: TextStyle(fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildProgressStep(BuildContext context) {
    final palette = context.palette;
    final progress = _progress;
    return Padding(
      padding: const EdgeInsets.fromLTRB(30, 28, 30, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: SizedBox(
              width: 74,
              height: 74,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CircularProgressIndicator(
                    value: _progressValue,
                    strokeWidth: 5,
                    backgroundColor: palette.border,
                  ),
                  Icon(
                    Icons.graphic_eq_rounded,
                    size: 28,
                    color: palette.brandStrong,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            progress?.message ?? '正在准备…',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Text(
            _stageLabel(progress?.stage),
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
          ),
          const SizedBox(height: 18),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: palette.codeBackground,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: palette.border),
              ),
              child: ListView(
                controller: _logScroll,
                children: [
                  for (final line in _log)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Text(
                        line,
                        style: TextStyle(
                          fontFamily: AppTokens.monoFamily,
                          fontSize: 10.5,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: TextStyle(color: palette.danger, fontSize: 12),
            ),
            Row(
              children: [
                TextButton(
                  onPressed: () => setState(() {
                    _step = 1;
                    _processing = false;
                  }),
                  child: const Text('返回修改'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('关闭'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDoneStep(BuildContext context) {
    final palette = context.palette;
    final result = _result;
    return Padding(
      padding: const EdgeInsets.all(30),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: palette.brandSoft,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.check_rounded,
              size: 34,
              color: palette.brandStrong,
            ),
          ),
          const SizedBox(height: 16),
          Text('笔记已生成', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 6),
          Text(
            result?.title ?? _title,
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: palette.textSecondary),
          ),
          if (result != null) ...[
            const SizedBox(height: 8),
            Text(
              '${result.transcript.text.length} 字 · '
              '${result.duration == null ? '时长未知' : _formatDuration(result.duration!)}',
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
            ),
          ],
          const SizedBox(height: 22),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              OutlinedButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('稍后查看'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () {
                  final appState = _appState;
                  appState.setSection(AppSection.notes);
                  if (result != null) appState.selectNote(result.noteId);
                  Navigator.of(context).pop();
                },
                child: const Text('打开笔记'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => setState(() {
              _step = 0;
              _result = null;
              _probe = null;
              _localPath = null;
              _url.clear();
              _log.clear();
              _progress = null;
            }),
            child: const Text('再导入一个'),
          ),
        ],
      ),
    );
  }

  Widget _buildFooter(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.border)),
      ),
      child: Row(
        children: [
          if (_step == 1)
            TextButton(
              onPressed: () => setState(() => _step = 0),
              child: const Text('返回'),
            ),
          const Spacer(),
          if (_step == 1)
            FilledButton.icon(
              onPressed: _start,
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: const Text('开始转录并生成笔记'),
            )
          else if (_step == 0)
            Text(
              '提示：首次使用会下载所需模型，可能需要几分钟',
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
            ),
        ],
      ),
    );
  }

  Widget _thumbPlaceholder(AppPalette palette) => Container(
    width: 150,
    height: 88,
    decoration: BoxDecoration(
      color: palette.surfaceSunken,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Icon(Icons.movie_outlined, size: 26, color: palette.textTertiary),
  );

  String _toolLabel(MediaTool tool) => switch (tool) {
    MediaTool.ffmpeg => 'FFmpeg',
    MediaTool.ytDlp => 'yt-dlp',
    MediaTool.whisper => 'whisper.cpp',
  };

  String _stageLabel(String? stage) => switch (stage) {
    'download' => '下载中',
    'model' => '准备模型',
    'extract' => '提取音频',
    'transcribe' => '本地转录',
    'install' => '安装引擎',
    'done' => '完成',
    _ => '处理中',
  };

  String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}

class _ChoiceWrap extends StatelessWidget {
  const _ChoiceWrap({
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String value;
  final Map<String, String> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final entry in options.entries)
          InkWell(
            onTap: () => onChanged(entry.key),
            borderRadius: BorderRadius.circular(AppTokens.radiusFull),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
              decoration: BoxDecoration(
                color: value == entry.key
                    ? palette.brandSoft
                    : palette.surfaceSunken,
                borderRadius: BorderRadius.circular(AppTokens.radiusFull),
                border: Border.all(
                  color: value == entry.key
                      ? palette.brand.withValues(alpha: 0.4)
                      : palette.border,
                ),
              ),
              child: Text(
                entry.value,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: value == entry.key
                      ? palette.brandStrong
                      : palette.textSecondary,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _StepDot extends StatelessWidget {
  const _StepDot({
    required this.index,
    required this.label,
    required this.active,
  });

  final int index;
  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 18,
          height: 18,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? palette.brand : palette.border,
            shape: BoxShape.circle,
          ),
          child: Text(
            '${index + 1}',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 9,
              height: 1,
              color: active ? Colors.white : palette.textTertiary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: active ? palette.brandStrong : palette.textTertiary,
            fontSize: 10,
            height: 1.2,
          ),
        ),
      ],
    );
  }
}

class _StepLine extends StatelessWidget {
  const _StepLine({required this.palette});
  final AppPalette palette;

  @override
  Widget build(BuildContext context) => Container(
    width: 14,
    height: 1,
    margin: const EdgeInsets.symmetric(horizontal: 4),
    color: palette.border,
  );
}
