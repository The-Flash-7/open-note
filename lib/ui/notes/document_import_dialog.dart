// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' hide Text;

import '../../app/app_scope.dart';
import '../../app/app_state.dart';
import '../../services/document_import_service.dart';
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';

/// Opens the document importer. Successful files become notes; the first one
/// is selected so the user lands on something they can read immediately.
Future<void> showDocumentImportDialog(
  BuildContext context, {
  AppState? appState,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _DocumentImportDialog(appState: appState),
  );
}

class _DocumentImportDialog extends StatefulWidget {
  const _DocumentImportDialog({this.appState});

  final AppState? appState;

  @override
  State<_DocumentImportDialog> createState() => _DocumentImportDialogState();
}

class _DocumentImportDialogState extends State<_DocumentImportDialog> {
  final List<DocumentImportResult> _results = [];
  bool _importing = false;
  bool _picking = false;
  int _completed = 0;
  int _total = 0;
  String _currentName = '';

  int get _successCount => _results.where((result) => result.ok).length;
  int get _failureCount => _results.where((result) => !result.ok).length;

  Future<void> _pickAndImport() async {
    if (_importing || _picking) return;
    setState(() => _picking = true);
    List<PlatformFile> picked;
    try {
      picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: documentImportExtensions,
        dialogTitle: context.tr('选择要导入的文档'),
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          _results.add(
            DocumentImportResult(
              sourcePath: '',
              fileName: '选择文件',
              error: '无法打开文件选择器：$error',
            ),
          );
        });
      }
      return;
    } finally {
      if (mounted) setState(() => _picking = false);
    }
    final paths = [
      for (final file in picked)
        if (file.path != null) file.path!,
    ];
    if (paths.isEmpty || !mounted) return;
    await _import(paths);
  }

  Future<void> _import(List<String> paths) async {
    if (_importing) return;
    setState(() {
      _importing = true;
      _completed = 0;
      _total = paths.length;
      _currentName = '';
    });
    final services = AppScope.servicesOf(context);
    try {
      final imported = await services.documentImport.importPaths(
        paths,
        onProgress: (completed, total, name) {
          if (!mounted) return;
          setState(() {
            _completed = completed;
            _total = total;
            _currentName = name;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _results.addAll(imported);
        _importing = false;
      });
      final first = imported.where((result) => result.ok).firstOrNull;
      if (first?.noteId != null) {
        // Let the editor/state follow the newest imported note while the
        // result list is still on screen for the user to review.
        widget.appState?.setSection(AppSection.notes);
        widget.appState?.selectNote(first!.noteId);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _results.add(
          DocumentImportResult(sourcePath: '', fileName: '导入', error: '$error'),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final styles = theme.textTheme;
    final allDone = !_importing && _results.isNotEmpty;
    final summary = _importing
        ? '正在导入 $_completed/$_total${_currentName.isEmpty ? '' : ' · $_currentName'}'
        : _results.isEmpty
        ? '支持 PDF、Word、TXT、Markdown、HTML、PPTX'
        : '已导入 $_successCount 篇${_failureCount == 0 ? '' : ' · $_failureCount 篇失败'}';

    return Dialog(
      backgroundColor: palette.surfaceElevated,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 720),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 22, 12, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: palette.brandSoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.upload_file_rounded,
                      size: 18,
                      color: palette.brandStrong,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('导入文档为笔记', style: styles.headlineSmall),
                        const SizedBox(height: 4),
                        Text(
                          summary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: styles.bodySmall?.copyWith(
                            color: palette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _importing
                        ? null
                        : () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close_rounded, size: 18),
                    tooltip: context.tr('关闭'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                'PDF / DOCX 会尽量保留标题、段落、列表和表格，原始文件保存在附件里；PDF / PPTX 使用本地解析引擎；'
                '扫描版 PDF 没有文字层，需要先做 OCR。旧版 .doc / RTF 依赖系统里已安装的文本转换工具。',
                style: styles.bodySmall?.copyWith(
                  color: palette.textTertiary,
                  height: 1.55,
                ),
              ),
            ),
            if (_importing) ...[
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppTokens.radiusFull),
                  child: LinearProgressIndicator(
                    value: _total == 0 ? null : _completed / _total,
                    minHeight: 4,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                child: Row(
                  children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: palette.brand,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _completed >= _total
                            ? '正在收尾…'
                            : '正在解析 ${_currentName.isEmpty ? '文档' : _currentName}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: styles.labelSmall?.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (_results.isNotEmpty) ...[
              const SizedBox(height: 14),
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 270),
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          for (final result in _results)
                            _ImportResultRow(result: result),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ] else if (!_importing) ...[
              const SizedBox(height: 22),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 18,
                  ),
                  decoration: BoxDecoration(
                    color: palette.surfaceSunken,
                    borderRadius: BorderRadius.circular(AppTokens.radiusMD),
                    border: Border.all(color: palette.border),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.folder_open_rounded,
                        size: 20,
                        color: palette.textTertiary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '可以一次选择多个文件；导入过程不会修改原文件。',
                          style: styles.bodySmall?.copyWith(
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (allDone)
                    TextButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      child: const Text('完成'),
                    ),
                  if (allDone || _importing) const SizedBox(width: 8),
                  if (!_importing)
                    FilledButton.icon(
                      onPressed: _picking ? null : _pickAndImport,
                      icon: const Icon(Icons.upload_file_rounded, size: 17),
                      label: Text(_results.isEmpty ? '选择文件' : '继续导入'),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImportResultRow extends StatelessWidget {
  const _ImportResultRow({required this.result});

  final DocumentImportResult result;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ok = result.ok;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: palette.surfaceSunken,
        borderRadius: BorderRadius.circular(AppTokens.radiusSM),
      ),
      child: Row(
        children: [
          Icon(
            ok ? Icons.check_circle_rounded : Icons.error_outline_rounded,
            size: 16,
            color: ok ? palette.success : palette.danger,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  result.title ?? result.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: palette.textPrimary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (!ok && result.error != null)
                  Text(
                    result.error!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(
                      context,
                    ).textTheme.labelSmall?.copyWith(color: palette.danger),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
