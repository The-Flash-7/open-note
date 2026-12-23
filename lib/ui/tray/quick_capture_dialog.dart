// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';

import '../components/app_text.dart';
import '../i18n/app_localizations.dart';
import '../theme/app_palette.dart';

/// In-window quick capture for Windows.
///
/// The secondary tray window is created on the same platform thread as the
/// main window. Windows keeps the main window as that thread's active window,
/// so the popover can receive mouse events but never keyboard focus. Showing
/// the same form inside the main window avoids the secondary-window focus
/// problem entirely. macOS and Linux keep using the popover.
Future<bool> showQuickCaptureDialog(
  BuildContext context, {
  required Future<Object?> Function(Map<String, Object?> arguments) onSave,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _QuickCaptureDialog(onSave: onSave),
  );
  return result ?? false;
}

class _QuickCaptureDialog extends StatefulWidget {
  const _QuickCaptureDialog({required this.onSave});

  final Future<Object?> Function(Map<String, Object?> arguments) onSave;

  @override
  State<_QuickCaptureDialog> createState() => _QuickCaptureDialogState();
}

class _QuickCaptureDialogState extends State<_QuickCaptureDialog> {
  final TextEditingController _title = TextEditingController();
  final TextEditingController _content = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _content.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final content = _content.text.trim();
    if (content.isEmpty) {
      setState(() => _error = '写点什么再保存吧');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final result = await widget.onSave({
      'title': _title.text.trim(),
      'content': content,
    });
    if (!mounted) return;
    if (result is Map && result['ok'] == true) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _saving = false;
      _error = result is Map ? (result['error']?.toString() ?? '保存失败') : '保存失败';
    });
  }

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
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.enter, control: true):
                  _save,
              const SingleActivator(LogicalKeyboardKey.enter, meta: true):
                  _save,
            },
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
                      child: Icon(
                        Icons.bolt_rounded,
                        size: 17,
                        color: palette.brandStrong,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '随手记',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: palette.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '先记下来，稍后再整理。',
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: palette.textTertiary),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _title,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    hintText: context.tr('标题（可选）'),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _content,
                  autofocus: true,
                  minLines: 4,
                  maxLines: 7,
                  textAlignVertical: TextAlignVertical.top,
                  decoration: InputDecoration(
                    hintText: context.tr('灵感、片段、待办、突然想到的一句话…'),
                    alignLabelWithHint: true,
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: TextStyle(color: palette.danger, fontSize: 12),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(
                      'Ctrl + Enter 保存',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.textTertiary,
                      ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      child: const Text('取消'),
                    ),
                    const SizedBox(width: 6),
                    FilledButton.icon(
                      onPressed: _saving ? null : _save,
                      icon: _saving
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.check_rounded, size: 16),
                      label: const Text('保存'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
