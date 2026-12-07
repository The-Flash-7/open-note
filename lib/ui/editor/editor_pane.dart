// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Text;
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_highlight/flutter_highlight.dart';
import 'package:flutter_highlight/themes/atom-one-dark.dart';
import 'package:flutter_highlight/themes/github.dart';
import 'package:image_picker/image_picker.dart';

import '../../app/app_scope.dart';
import '../../app/app_state.dart';
import '../../domain/note.dart';
import '../../services/desktop/clipboard_bridge.dart';
import '../../services/image_paste.dart';
import '../common/formats.dart';
import '../components/app_dialog.dart';
import '../components/app_toast.dart';
import '../components/empty_state.dart';
import '../markdown/markdown_view.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';
import '../notes/category_manager.dart';
import '../notes/notes_controller.dart';

enum _EditorMode { write, split, preview }

/// Replaces the text editor's plain-text paste so the Markdown editor can
/// accept images from the clipboard, Finder and image URLs.
class _PasteMarkdownIntent extends Intent {
  const _PasteMarkdownIntent();
}

class EditorPane extends StatefulWidget {
  const EditorPane({
    super.key,
    required this.notes,
    required this.appState,
    this.compact = false,
    this.onBack,
  });

  final NotesController notes;
  final AppState appState;
  final bool compact;
  final VoidCallback? onBack;

  @override
  State<EditorPane> createState() => _EditorPaneState();
}

class _EditorPaneState extends State<EditorPane> {
  // All header actions share one square footprint so the icon-only buttons and
  // the overflow menu line up exactly and offer the same comfortable hit area.
  static const double _headerActionSize = 34;

  final TextEditingController _title = TextEditingController();
  final TextEditingController _content = TextEditingController();
  final FocusNode _contentFocus = FocusNode();
  final FocusNode _titleFocus = FocusNode();
  String? _noteId;
  // Mirrors `AppState.editorMode`. The workspace is torn down whenever the
  // user visits Tasks, Skills or Settings, so the layout has to live outside
  // this widget or it snaps back to split view on every return.
  _EditorMode _mode = _EditorMode.preview;
  bool _modeInitialized = false;

  NotesController get notes => widget.notes;

  @override
  void initState() {
    super.initState();
    notes.addListener(_onNotesChanged);
    // Selecting a note id (citation chip, task link, media import) used to only
    // move `AppState.selectedNoteId`; nothing loaded it into the reading pane,
    // so "open note" looked like it did nothing. The editor follows the state.
    widget.appState.addListener(_onAppStateChanged);
    _onNotesChanged();
    // Restore what the app was left on even when the list filters it out (a
    // note in the trash, for example); otherwise the pane opens empty while a
    // note id is still selected.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onAppStateChanged();
    });
  }

  void _onAppStateChanged() {
    final id = widget.appState.selectedNoteId;
    if (id == null || notes.selected?.id == id) return;
    notes.select(id);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_modeInitialized) {
      _modeInitialized = true;
      _mode = widget.compact
          ? _EditorMode.write
          : _modeFromName(widget.appState.editorMode);
      if (kDebugMode) {
        final devMode = Platform.environment['OPENNOTE_DEV_EDITOR_MODE'];
        _mode = switch (devMode) {
          'write' => _EditorMode.write,
          'preview' => _EditorMode.preview,
          'split' => _EditorMode.split,
          _ => _mode,
        };
      }
    }
  }

  /// Switching layout is a preference, not note content: remember it in the
  /// shell state so leaving Notes and coming back keeps the same view.
  void _chooseMode(_EditorMode mode) {
    if (_mode == mode) return;
    setState(() => _mode = mode);
    if (!widget.compact) widget.appState.setEditorMode(mode.name);
  }

  static _EditorMode _modeFromName(String name) => switch (name) {
    'write' => _EditorMode.write,
    'split' => _EditorMode.split,
    _ => _EditorMode.preview,
  };

  @override
  void dispose() {
    notes.removeListener(_onNotesChanged);
    widget.appState.removeListener(_onAppStateChanged);
    notes.flush();
    _title.dispose();
    _content.dispose();
    _contentFocus.dispose();
    _titleFocus.dispose();
    super.dispose();
  }

  void _onNotesChanged() {
    final note = notes.selected;
    if (note == null) {
      if (_noteId != null) {
        _noteId = null;
        _title.clear();
        _content.clear();
        setState(() {});
      }
      return;
    }
    if (_noteId != note.id) {
      _noteId = note.id;
      _title.text = note.title;
      _content.text = note.content;
      // A brand-new note should be ready to type into: preview is the default
      // for reading a note, but "new note" means "write one now". This is a
      // one-off override and is not persisted, so opening an existing note
      // later still uses the remembered layout.
      if (!widget.compact && notes.lastCreatedId == note.id) {
        notes.consumeCreated(note.id);
        _mode = _EditorMode.write;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _noteId == note.id) _titleFocus.requestFocus();
        });
      }
      setState(() {});
      return;
    }
    if (!notes.dirty) {
      if (_title.text != note.title) _title.text = note.title;
      if (_content.text != note.content) {
        final selection = _content.selection;
        _content.text = note.content;
        if (selection.isValid && selection.end <= note.content.length) {
          _content.selection = selection;
        }
      }
      setState(() {});
    }
  }

  void _onTitleChanged(String value) {
    if (_noteId == null) return;
    notes.updateDraft(title: value);
    if (mounted) setState(() {});
  }

  void _onContentChanged(String value) {
    if (_noteId == null) return;
    notes.updateDraft(content: value);
    if (mounted) setState(() {});
  }

  Future<void> _pickImage() async {
    final note = notes.selected;
    if (note == null) return;
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 2600,
        imageQuality: 92,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      await _insertImageBytes(bytes, picked.name, picked.mimeType);
    } catch (error) {
      if (mounted) {
        AppToast.show(context, '插入图片失败：$error', type: AppToastType.error);
      }
    }
  }

  Future<void> _insertImageBytes(
    Uint8List bytes,
    String fileName,
    String? mimeType, {
    String? alt,
    String? noteId,
  }) async {
    final target = noteId ?? notes.selected?.id;
    if (target == null) return;
    final store = AppScope.servicesOf(context).attachmentStore;
    final attachment = await store.saveBytes(
      noteId: target,
      bytes: bytes,
      fileName: fileName,
      mimeType: mimeType,
      kind: null,
    );
    if (!mounted || _noteId != target) return;
    final caption = alt ?? fileName.split('.').first;
    _insertText('![$caption](${store.markdownReference(attachment)})');
    await notes.flush();
  }

  Future<void> _insertImageFile(
    String path, {
    String? alt,
    String? noteId,
  }) async {
    final target = noteId ?? notes.selected?.id;
    if (target == null) return;
    final store = AppScope.servicesOf(context).attachmentStore;
    final attachment = await store.saveFile(
      noteId: target,
      sourcePath: path,
      fileName: path.split(Platform.pathSeparator).last,
    );
    if (!mounted || _noteId != target) return;
    final caption = alt ?? attachment.fileName?.split('.').first ?? '图片';
    _insertText('![$caption](${store.markdownReference(attachment)})');
    await notes.flush();
  }

  /// Cmd/Ctrl+V inside the Markdown editor.
  ///
  /// Flutter's default paste only understands plain text, which is why pasting
  /// a screenshot did nothing and pasting an image URL left a bare URL in the
  /// note. Images are copied into the note's local attachment folder first, so
  /// the preview works offline even when the source was a web URL.
  Future<void> _pasteMarkdown() async {
    final note = notes.selected;
    if (note == null) return;
    final noteId = note.id;
    try {
      final payload = await const ClipboardBridge().read();
      if (!mounted || _noteId != noteId) return;

      if (payload.hasImages) {
        var inserted = false;
        for (final path in payload.filePaths) {
          if (!ImagePasteSource.isImagePath(path)) continue;
          await _insertImageFile(path, alt: '', noteId: noteId);
          if (!mounted || _noteId != noteId) return;
          inserted = true;
        }
        for (final image in payload.images) {
          await _insertImageBytes(
            image.bytes,
            image.fileName,
            image.mimeType,
            alt: '',
            noteId: noteId,
          );
          if (!mounted || _noteId != noteId) return;
          inserted = true;
        }
        if (inserted) {
          if (mounted) {
            AppToast.show(
              context,
              context.tr('图片已保存到本地附件'),
              type: AppToastType.success,
            );
          }
          return;
        }
      }

      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
      if (!mounted || _noteId != noteId) return;
      if (text.isEmpty) return;

      final localPath = ImagePasteSource.localImagePath(text);
      if (localPath != null) {
        await _insertImageFile(localPath, alt: '', noteId: noteId);
        return;
      }

      final url = text.trim();
      if (ImagePasteSource.looksLikeImageUrl(url)) {
        final image = await ImagePasteSource.download(url);
        if (!mounted || _noteId != noteId) return;
        if (image != null) {
          await _insertImageBytes(
            image.bytes,
            image.fileName,
            image.mimeType,
            alt: '',
            noteId: noteId,
          );
          if (mounted) {
            AppToast.show(context, context.tr('网络图片已保存到本地附件'));
          }
          return;
        }
      }

      // Not an image: keep the normal text-paste behaviour, including
      // multi-line text and links.
      _insertText(text);
    } catch (error) {
      if (mounted) {
        AppToast.show(
          context,
          '${context.tr('粘贴失败')}：$error',
          type: AppToastType.error,
        );
      }
    }
  }

  Future<void> _onDrop(DropDoneDetails detail) async {
    if (detail.files.isEmpty) return;
    for (final file in detail.files) {
      final path = file.path;
      final lower = path.toLowerCase();
      final isImage = RegExp(
        r'\.(png|jpe?g|gif|webp|svg|bmp)$',
      ).hasMatch(lower);
      if (!isImage) {
        if (mounted) {
          AppToast.show(context, '暂只支持拖入图片', type: AppToastType.warning);
        }
        continue;
      }
      final bytes = await File(path).readAsBytes();
      await _insertImageBytes(
        bytes,
        path.split(Platform.pathSeparator).last,
        null,
      );
    }
  }

  void _insertText(String text) {
    final value = _content.text;
    final selection = _content.selection;
    final start = selection.isValid ? selection.start : value.length;
    final end = selection.isValid ? selection.end : value.length;
    final next = value.replaceRange(start, end, text);
    _content.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + text.length),
    );
    _onContentChanged(next);
    _contentFocus.requestFocus();
  }

  void _wrapSelection(String before, String after) {
    final value = _content.text;
    final selection = _content.selection;
    final start = selection.isValid ? selection.start : value.length;
    final end = selection.isValid ? selection.end : value.length;
    final selected = value.substring(start, end);
    final replacement = '$before$selected$after';
    final next = value.replaceRange(start, end, replacement);
    _content.value = TextEditingValue(
      text: next,
      selection: TextSelection(
        baseOffset: start + before.length,
        extentOffset: start + before.length + selected.length,
      ),
    );
    _onContentChanged(next);
    _contentFocus.requestFocus();
  }

  void _prefixLines(String prefix) {
    final value = _content.text;
    final selection = _content.selection;
    final start = selection.isValid ? selection.start : value.length;
    final end = selection.isValid ? selection.end : value.length;
    final lineStart = value.lastIndexOf('\n', start > 0 ? start - 1 : 0) + 1;
    final block = value.substring(lineStart, end);
    final lines = block.split('\n');
    final replaced = lines.map((line) => '$prefix$line').join('\n');
    final next = value.replaceRange(lineStart, end, replaced);
    _content.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: lineStart + replaced.length),
    );
    _onContentChanged(next);
    _contentFocus.requestFocus();
  }

  void _insertCodeBlock() {
    final selection = _content.selection;
    final selected = selection.isValid
        ? _content.text.substring(selection.start, selection.end)
        : '';
    final code = selected.isEmpty ? '代码' : selected;
    _insertText('\n```\n$code\n```\n');
  }

  Future<void> _addTag() async {
    final controller = TextEditingController();
    final tag = await showAppDialog<String>(
      context: context,
      title: '添加标签',
      maxWidth: 360,
      child: TextField(
        controller: controller,
        autofocus: true,
        decoration: InputDecoration(hintText: context.tr('输入标签名')),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(controller.text),
          child: const Text('添加'),
        ),
      ],
    );
    controller.dispose();
    if (tag != null && tag.trim().isNotEmpty) {
      await notes.addTag(tag);
    }
  }

  Future<void> _deleteNote() async {
    final note = notes.selected;
    if (note == null) return;
    if (!await showConfirmDialog(
      context,
      title: '移到回收站？',
      message: '《${note.title}》将被移入回收站，可以随时恢复。',
      confirmLabel: '移到回收站',
      destructive: true,
    )) {
      return;
    }
    await notes.delete(note.id);
    widget.appState.selectNote(null);
    if (mounted) {
      AppToast.show(context, '已移到回收站', type: AppToastType.success);
    }
  }

  Future<void> _duplicate() async {
    final note = notes.selected;
    if (note == null) return;
    final copy = await AppScope.servicesOf(context).noteService.create(
      title: '${note.title} 副本',
      content: note.content,
      format: note.format,
      categoryId: note.categoryId,
      tags: note.tags,
      sourceType: note.sourceType,
    );
    await notes.refresh();
    await notes.select(copy.id);
    if (mounted) AppToast.show(context, '已创建副本');
  }

  void _copyMarkdown() {
    final note = notes.selected;
    if (note == null) return;
    Clipboard.setData(ClipboardData(text: note.content));
    AppToast.show(
      context,
      note.format == NoteFormat.markdown ? 'Markdown 已复制' : '内容已复制',
    );
  }

  @override
  Widget build(BuildContext context) {
    final note = notes.selected;
    if (note == null) {
      return const EmptyState(
        icon: Icons.menu_book_outlined,
        title: '选择一篇笔记开始',
        description: '从左侧选择，或新建一篇笔记',
      );
    }
    final palette = context.palette;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () =>
            notes.flush(),
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () =>
            notes.flush(),
      },
      child: Focus(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(context, note),
            _buildMetaRow(context, note),
            Divider(height: 1, color: palette.border),
            // Keep the view switcher visible in every mode. In preview the
            // formatting tools collapse, but the user can always get back.
            _buildToolbar(context, note),
            Expanded(child: _buildBody(context, note)),
            _buildStatusBar(context, note),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, Note note) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 10, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.compact)
            IconButton(
              onPressed:
                  widget.onBack ?? () => widget.appState.selectNote(null),
              icon: const Icon(Icons.arrow_back_rounded, size: 20),
              tooltip: context.tr('返回'),
            ),
          Expanded(
            child: TextField(
              controller: _title,
              focusNode: _titleFocus,
              onChanged: _onTitleChanged,
              maxLines: null,
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w600,
                height: 1.25,
              ),
              decoration: InputDecoration(
                hintText: context.tr('未命名笔记'),
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintStyle: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  color: palette.textTertiary,
                ),
              ),
            ),
          ),
          SizedBox(
            height: _headerActionSize,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _headerAction(
                  tooltip: note.isFavorite ? '取消收藏' : '收藏',
                  onPressed: () => notes.toggleFavorite(note.id),
                  icon: note.isFavorite
                      ? Icons.star_rounded
                      : Icons.star_border_rounded,
                  color: note.isFavorite
                      ? palette.accent
                      : palette.textTertiary,
                ),
                const SizedBox(width: 2),
                _headerAction(
                  tooltip: note.isPinned ? '取消置顶' : '置顶',
                  onPressed: () => notes.togglePinned(note.id),
                  icon: note.isPinned
                      ? Icons.push_pin_rounded
                      : Icons.push_pin_outlined,
                  color: note.isPinned ? palette.accent : palette.textTertiary,
                ),
                const SizedBox(width: 2),
                _headerAction(
                  tooltip: context.tr('删除笔记'),
                  onPressed: _deleteNote,
                  icon: Icons.delete_outline_rounded,
                  color: palette.textTertiary,
                ),
                const SizedBox(width: 2),
                PopupMenuButton<String>(
                  tooltip: context.tr('更多'),
                  onSelected: (value) async {
                    switch (value) {
                      case 'duplicate':
                        await _duplicate();
                        break;
                      case 'copy':
                        _copyMarkdown();
                        break;
                      case 'delete':
                        await _deleteNote();
                        break;
                    }
                  },
                  itemBuilder: (context) => [
                    const PopupMenuItem(
                      value: 'duplicate',
                      child: Text('创建副本'),
                    ),
                    PopupMenuItem(
                      value: 'copy',
                      child: Text(
                        note.format == NoteFormat.markdown
                            ? '复制 Markdown'
                            : '复制内容',
                      ),
                    ),
                    const PopupMenuDivider(),
                    const PopupMenuItem(value: 'delete', child: Text('移到回收站')),
                  ],
                  padding: EdgeInsets.zero,
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: _headerActionSize,
                    height: _headerActionSize,
                    child: Center(
                      child: Icon(
                        Icons.more_horiz_rounded,
                        size: 19,
                        color: palette.textTertiary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _headerAction({
    required String tooltip,
    required VoidCallback onPressed,
    required IconData icon,
    required Color color,
  }) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      style: IconButton.styleFrom(
        fixedSize: const Size.square(_headerActionSize),
        padding: EdgeInsets.zero,
        iconSize: 19,
        foregroundColor: color,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      icon: Icon(icon),
    );
  }

  Widget _buildMetaRow(BuildContext context, Note note) {
    final palette = context.palette;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Builder(
            builder: (chipContext) => _MetaChip(
              icon: Icons.article_outlined,
              label: switch (note.format) {
                NoteFormat.markdown => 'Markdown',
                NoteFormat.plainText => '纯文本',
                NoteFormat.code => '代码',
              },
              onTap: () => _showFormatMenu(chipContext),
            ),
          ),
          Builder(
            builder: (chipContext) => _MetaChip(
              icon: Icons.folder_outlined,
              label: _categoryLabel(note.categoryId),
              onTap: () => _showCategoryMenu(chipContext),
            ),
          ),
          for (final tag in note.tags)
            InputChip(
              label: Text('#$tag'),
              onDeleted: () => notes.removeTag(tag),
              deleteIcon: const Icon(Icons.close_rounded, size: 13),
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 3),
              labelStyle: theme.textTheme.labelSmall?.copyWith(
                color: palette.brandStrong,
              ),
              backgroundColor: palette.brandSoft,
              side: BorderSide(color: palette.brand.withValues(alpha: 0.2)),
            ),
          InkWell(
            onTap: _addTag,
            borderRadius: BorderRadius.circular(AppTokens.radiusFull),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.add_rounded,
                    size: 13,
                    color: palette.textTertiary,
                  ),
                  const SizedBox(width: 2),
                  Text(
                    '标签',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: palette.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),
          Text(
            '${note.content.length} 字符',
            style: theme.textTheme.labelSmall?.copyWith(
              color: palette.textTertiary,
            ),
          ),
        ],
      ),
    );
  }

  String _categoryLabel(String? id) {
    if (id == null) return '未分类';
    for (final category in notes.categories) {
      if (category.id == id) return category.name;
    }
    return '未分类';
  }

  /// Anchors a popup directly below [anchor] so menus never drift to a
  /// hard-coded screen position.
  Future<T?> _showAnchoredMenu<T>(
    BuildContext anchor,
    List<PopupMenuEntry<T>> items,
  ) {
    final box = anchor.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(anchor).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return Future.value();
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final bottomRight = box.localToGlobal(
      box.size.bottomRight(Offset.zero),
      ancestor: overlay,
    );
    return showMenu<T>(
      context: anchor,
      position: RelativeRect.fromLTRB(
        topLeft.dx,
        bottomRight.dy + 4,
        overlay.size.width - bottomRight.dx,
        overlay.size.height - bottomRight.dy,
      ),
      constraints: BoxConstraints(
        maxHeight: (overlay.size.height - bottomRight.dy - 12).clamp(
          160.0,
          640.0,
        ),
      ),
      items: items,
    );
  }

  Future<void> _showFormatMenu(BuildContext context) async {
    final note = notes.selected;
    if (note == null) return;
    final selected = await _showAnchoredMenu<NoteFormat>(context, const [
      PopupMenuItem(value: NoteFormat.markdown, child: Text('Markdown')),
      PopupMenuItem(value: NoteFormat.plainText, child: Text('纯文本')),
      PopupMenuItem(value: NoteFormat.code, child: Text('代码')),
    ]);
    if (selected != null) await notes.setFormat(selected);
  }

  Future<void> _showCategoryMenu(BuildContext context) async {
    final note = notes.selected;
    if (note == null) return;
    await notes.refreshCategories();
    if (!context.mounted) return;
    final selected = await _showAnchoredMenu<String>(context, [
      const PopupMenuItem<String>(value: '__none__', child: Text('未分类')),
      for (final category in notes.orderedCategories)
        PopupMenuItem<String>(
          value: category.id,
          child: Text('${'  ' * category.level}${category.name}'),
        ),
      const PopupMenuDivider(),
      const PopupMenuItem<String>(value: '__manage__', child: Text('管理分类…')),
    ]);
    if (selected == null) return;
    if (selected == '__manage__') {
      if (!context.mounted) return;
      await showCategoryManager(context, notes: notes);
      return;
    }
    await notes.setCategory(selected == '__none__' ? null : selected);
  }

  Widget _buildToolbar(BuildContext context, Note note) {
    final palette = context.palette;
    final previewing = _mode == _EditorMode.preview;
    final markdown = note.format == NoteFormat.markdown;
    final code = note.format == NoteFormat.code;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.border)),
        color: palette.surface,
      ),
      child: Row(
        children: [
          if (previewing)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Row(
                children: [
                  Icon(
                    Icons.visibility_outlined,
                    size: 14,
                    color: palette.textTertiary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '预览模式',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: palette.textTertiary,
                    ),
                  ),
                ],
              ),
            )
          else if (markdown)
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: _markdownTools(context)),
              ),
            )
          else ...[
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Row(
                  children: [
                    Icon(
                      code ? Icons.code_rounded : Icons.text_snippet_outlined,
                      size: 14,
                      color: palette.textTertiary,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        context.tr(
                          code
                              ? '代码编辑器 · 等宽字体 · 预览带语法高亮'
                              : '纯文本编辑器 · 不解析 Markdown',
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: palette.textTertiary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (previewing) const Spacer(),
          _ModeButton(
            selected: _mode == _EditorMode.write,
            icon: Icons.edit_outlined,
            tooltip: context.tr('编辑'),
            onTap: () => _chooseMode(_EditorMode.write),
          ),
          if (!widget.compact)
            _ModeButton(
              selected: _mode == _EditorMode.split,
              icon: Icons.vertical_split_rounded,
              tooltip: context.tr('分栏'),
              onTap: () => _chooseMode(_EditorMode.split),
            ),
          _ModeButton(
            selected: _mode == _EditorMode.preview,
            icon: Icons.visibility_outlined,
            tooltip: context.tr('预览'),
            onTap: () => _chooseMode(_EditorMode.preview),
          ),
        ],
      ),
    );
  }

  /// Markdown formatting tools. The row scrolls horizontally when the
  /// editor is narrow instead of overflowing the toolbar.
  List<Widget> _markdownTools(BuildContext context) {
    final palette = context.palette;
    return [
      _ToolButton(
        icon: Icons.format_bold_rounded,
        tooltip: context.tr('加粗'),
        onTap: () => _wrapSelection('**', '**'),
      ),
      _ToolButton(
        icon: Icons.format_italic_rounded,
        tooltip: context.tr('斜体'),
        onTap: () => _wrapSelection('*', '*'),
      ),
      _ToolButton(
        icon: Icons.title_rounded,
        tooltip: context.tr('标题'),
        onTap: () => _prefixLines('## '),
      ),
      _Divider(palette: palette),
      _ToolButton(
        icon: Icons.format_list_bulleted_rounded,
        tooltip: context.tr('无序列表'),
        onTap: () => _prefixLines('- '),
      ),
      _ToolButton(
        icon: Icons.format_list_numbered_rounded,
        tooltip: context.tr('有序列表'),
        onTap: () => _prefixLines('1. '),
      ),
      _ToolButton(
        icon: Icons.check_box_outlined,
        tooltip: context.tr('任务清单'),
        onTap: () => _prefixLines('- [ ] '),
      ),
      _ToolButton(
        icon: Icons.format_quote_rounded,
        tooltip: context.tr('引用'),
        onTap: () => _prefixLines('> '),
      ),
      _ToolButton(
        icon: Icons.code_rounded,
        tooltip: context.tr('代码块'),
        onTap: _insertCodeBlock,
      ),
      _Divider(palette: palette),
      _ToolButton(
        icon: Icons.link_rounded,
        tooltip: context.tr('链接'),
        onTap: () => _wrapSelection('[', '](https://)'),
      ),
      _ToolButton(
        icon: Icons.image_outlined,
        tooltip: context.tr('插入图片'),
        onTap: _pickImage,
      ),
    ];
  }

  Widget _buildBody(BuildContext context, Note note) {
    final palette = context.palette;
    final markdown = note.format == NoteFormat.markdown;
    final code = note.format == NoteFormat.code;
    final field = Container(
      color: code ? palette.codeBackground : palette.surface,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: TextField(
        controller: _content,
        focusNode: _contentFocus,
        onChanged: _onContentChanged,
        maxLines: null,
        expands: true,
        textAlignVertical: TextAlignVertical.top,
        keyboardType: TextInputType.multiline,
        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
          height: code ? 1.65 : 1.8,
          fontSize: code ? 13.5 : null,
          color: palette.noteText,
          fontFamily: code ? AppTokens.monoFamily : null,
        ),
        decoration: InputDecoration(
          hintText: context.tr(
            markdown
                ? '开始写点什么…  支持 Markdown、粘贴/拖入图片、⌘S 保存'
                : code
                ? '在此粘贴或编写代码…  预览会按语言高亮'
                : '开始输入纯文本…  不会解析 Markdown 语法',
          ),
          hintStyle: TextStyle(color: palette.textTertiary),
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: EdgeInsets.zero,
        ),
      ),
    );
    final editor = markdown
        ? DropTarget(
            onDragDone: _onDrop,
            child: Shortcuts(
              shortcuts: const <ShortcutActivator, Intent>{
                SingleActivator(LogicalKeyboardKey.keyV, meta: true):
                    _PasteMarkdownIntent(),
                SingleActivator(LogicalKeyboardKey.keyV, control: true):
                    _PasteMarkdownIntent(),
              },
              child: Actions(
                actions: <Type, Action<Intent>>{
                  _PasteMarkdownIntent: CallbackAction<_PasteMarkdownIntent>(
                    onInvoke: (_) {
                      _pasteMarkdown();
                      return null;
                    },
                  ),
                },
                child: field,
              ),
            ),
          )
        : field;

    if (_mode == _EditorMode.write) return editor;
    if (widget.compact || _mode == _EditorMode.preview) {
      return _buildPreview(context, note);
    }
    return Row(
      children: [
        Expanded(child: editor),
        VerticalDivider(width: 1, color: palette.border),
        Expanded(child: _buildPreview(context, note)),
      ],
    );
  }

  Widget _buildPreview(BuildContext context, Note note) {
    final palette = context.palette;
    final content = _content.text;
    final code = note.format == NoteFormat.code;
    return Container(
      color: palette.surface,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(code ? 20 : 28, 20, code ? 20 : 28, 40),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: AppTokens.contentMaxWidth,
            ),
            // A loosely constrained SelectableText shrink-wraps to its longest
            // line; Center then centers that narrow block and short notes look
            // centered. Filling the reading column keeps text anchored to the
            // left, like a normal document.
            child: SizedBox(
              width: double.infinity,
              child: content.trim().isEmpty
                  ? const EmptyState(
                      icon: Icons.visibility_outlined,
                      title: '预览会显示在这里',
                      compact: true,
                    )
                  : switch (note.format) {
                      NoteFormat.markdown => MarkdownView(
                        data: content,
                        noteId: note.id,
                        onTapLink: (url) {
                          AppToast.show(context, '链接：$url');
                        },
                      ),
                      NoteFormat.plainText => SelectableText(
                        content,
                        textAlign: TextAlign.left,
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                          height: 1.8,
                          color: palette.noteText,
                        ),
                      ),
                      NoteFormat.code => _buildCodePreview(
                        context,
                        note,
                        content,
                      ),
                    },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCodePreview(BuildContext context, Note note, String code) {
    final palette = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final language = _codeLanguage(note);
    return Container(
      decoration: BoxDecoration(
        color: palette.codeBackground,
        border: Border.all(color: palette.border),
        borderRadius: BorderRadius.circular(AppTokens.radiusMD),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 34,
            padding: const EdgeInsets.only(left: 12, right: 4),
            decoration: BoxDecoration(
              color: palette.surfaceSunken,
              border: Border(bottom: BorderSide(color: palette.border)),
            ),
            child: Row(
              children: [
                Icon(Icons.code_rounded, size: 14, color: palette.textTertiary),
                const SizedBox(width: 6),
                Text(
                  language.toUpperCase(),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: palette.textTertiary,
                    letterSpacing: 0.6,
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: context.tr('复制代码'),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: code));
                    AppToast.show(context, '代码已复制');
                  },
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 28,
                    height: 28,
                  ),
                  icon: Icon(
                    Icons.copy_rounded,
                    size: 14,
                    color: palette.textTertiary,
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: HighlightView(
              code,
              language: language,
              theme: isDark ? atomOneDarkTheme : githubTheme,
              padding: const EdgeInsets.all(18),
              textStyle: TextStyle(
                fontFamily: AppTokens.monoFamily,
                fontSize: 13,
                height: 1.65,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static const _codeLanguages = {
    'dart',
    'python',
    'javascript',
    'typescript',
    'json',
    'yaml',
    'html',
    'css',
    'sql',
    'bash',
    'shell',
    'java',
    'kotlin',
    'swift',
    'go',
    'rust',
    'c',
    'cpp',
    'csharp',
    'markdown',
    'text',
  };

  String _codeLanguage(Note note) {
    final explicit = note.language?.trim().toLowerCase();
    if (explicit != null && _codeLanguages.contains(explicit)) return explicit;
    final code = _content.text;
    bool matches(RegExp pattern) => pattern.hasMatch(code);
    if (matches(
          RegExp(r'\b(public|private)\s+(static\s+)?(class|interface|void)\b'),
        ) ||
        code.contains('System.out.')) {
      return 'java';
    }
    if (matches(RegExp(r'^\s*using\s+System\b', multiLine: true))) {
      return 'csharp';
    }
    if (code.contains("import 'package:") ||
        code.contains('import "package:') ||
        matches(RegExp(r'\bvoid\s+main\s*\('))) {
      return 'dart';
    }
    if (matches(RegExp(r'^\s*def\s+\w+\s*\(', multiLine: true)) ||
        matches(RegExp(r'^\s*(from|import)\s+\w+', multiLine: true))) {
      return 'python';
    }
    if (matches(
      RegExp(r'^\s*<!DOCTYPE\s+html', caseSensitive: false, multiLine: true),
    )) {
      return 'html';
    }
    if (matches(
      RegExp(
        r'^\s*(SELECT|INSERT|UPDATE|DELETE)\s+',
        caseSensitive: false,
        multiLine: true,
      ),
    )) {
      return 'sql';
    }
    if (matches(RegExp(r'^\s*[{\[]', multiLine: true)) &&
        matches(RegExp(r'"[^"]+"\s*:'))) {
      return 'json';
    }
    if (matches(RegExp(r'^\s*(const|let|var|function)\s+', multiLine: true))) {
      return 'javascript';
    }
    if (matches(
      RegExp(r'^\s*(#include|int\s+main|using\s+namespace)', multiLine: true),
    )) {
      return 'cpp';
    }
    if (matches(RegExp(r'^\s*(package|func)\s+', multiLine: true))) {
      return 'go';
    }
    return 'text';
  }

  Widget _buildStatusBar(BuildContext context, Note note) {
    final palette = context.palette;
    final theme = Theme.of(context);
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(top: BorderSide(color: palette.border)),
      ),
      child: Row(
        children: [
          AnimatedSwitcher(
            duration: AppTokens.motionFast,
            child: Row(
              key: ValueKey(notes.dirty),
              children: [
                Icon(
                  notes.dirty
                      ? Icons.cloud_upload_outlined
                      : Icons.cloud_done_outlined,
                  size: 13,
                  color: notes.dirty ? palette.accent : palette.success,
                ),
                const SizedBox(width: 5),
                Text(
                  notes.dirty ? '保存中…' : '已保存',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: palette.textTertiary,
                  ),
                ),
              ],
            ),
          ),
          const Spacer(),
          Text(
            '${_wordCount(_content.text)} 字 · 更新于 ${Formats.relativeTime(note.updatedAt)}',
            style: theme.textTheme.labelSmall?.copyWith(
              color: palette.textTertiary,
            ),
          ),
        ],
      ),
    );
  }

  int _wordCount(String text) {
    final cjk = RegExp(r'[\u4e00-\u9fff]').allMatches(text).length;
    final latin = text
        .replaceAll(RegExp(r'[\u4e00-\u9fff]'), ' ')
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .length;
    return cjk + latin;
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTokens.radiusSM),
        child: Padding(
          padding: const EdgeInsets.all(7),
          child: Icon(icon, size: 17, color: context.palette.textSecondary),
        ),
      ),
    );
  }
}

class _ModeButton extends StatelessWidget {
  const _ModeButton({
    required this.selected,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final bool selected;
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTokens.radiusSM),
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: selected ? palette.brandSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(AppTokens.radiusSM),
          ),
          child: Icon(
            icon,
            size: 17,
            color: selected ? palette.brandStrong : palette.textTertiary,
          ),
        ),
      ),
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider({required this.palette});
  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 18,
      margin: const EdgeInsets.symmetric(horizontal: 5),
      color: palette.border,
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTokens.radiusFull),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(
          color: palette.surfaceSunken,
          borderRadius: BorderRadius.circular(AppTokens.radiusFull),
          border: Border.all(color: palette.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: palette.textTertiary),
            const SizedBox(width: 4),
            Text(
              label,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: palette.textSecondary),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.expand_more_rounded,
              size: 12,
              color: palette.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}
