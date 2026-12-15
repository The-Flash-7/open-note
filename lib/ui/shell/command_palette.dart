// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';
import 'package:flutter/services.dart';

import '../../agent/harness/agent_types.dart';
import '../../app/app_scope.dart';
import '../../app/app_state.dart';
import '../../domain/note.dart';
import '../assistant/chat_controller.dart';
import '../common/formats.dart';
import '../media/media_import_wizard.dart';
import '../notes/document_import_dialog.dart';
import '../notes/category_manager.dart';
import '../notes/notes_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';

/// Free-form palette input forwarded to Cici.
///
/// A leading `/` is a composer-style command prefix; it is not part of the
/// message the user wants the agent to read. Typing `/你好呀` and choosing
/// "让 Cici 处理" must send `你好呀`, not `/你好呀`.
String agentPromptFromPaletteInput(String input) {
  var text = input.trim();
  while (text.startsWith('/') || text.startsWith('／')) {
    text = text.substring(1).trimLeft();
  }
  return text;
}

Future<void> showCommandPalette(
  BuildContext context, {
  required NotesController notes,
  required ChatController chat,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭命令面板',
    barrierColor: Colors.black.withValues(alpha: 0.35),
    transitionDuration: AppTokens.motionNormal,
    pageBuilder: (context, animation, secondaryAnimation) =>
        _CommandPalette(notes: notes, chat: chat),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: AppTokens.curveStandard,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.97, end: 1).animate(curved),
          alignment: Alignment.topCenter,
          child: child,
        ),
      );
    },
  );
}

class _CommandPalette extends StatefulWidget {
  const _CommandPalette({required this.notes, required this.chat});
  final NotesController notes;
  final ChatController chat;

  @override
  State<_CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<_CommandPalette> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();
  final List<NoteSummary> _notes = [];
  Timer? _debounce;
  int _selected = 0;
  bool _searching = false;

  /// Typing `>` switches the palette into command-only mode. Without it the
  /// field searches notes and also narrows the command list.
  bool get _commandOnly => _controller.text.trimLeft().startsWith('>');
  String get _commandQuery {
    final text = _controller.text.trim();
    if (!_commandOnly) return text.toLowerCase();
    return text.substring(1).trim().toLowerCase();
  }

  List<_Command> get _commands {
    final state = AppScope.stateOf(context);
    final commands =
        [
          _Command(
            icon: Icons.add_rounded,
            label: '新建笔记',
            hint: '⌘N',
            keywords: 'new note create',
            action: () async {
              final note = await widget.notes.create();
              if (note != null) state.selectNote(note.id);
            },
          ),
          _Command(
            icon: Icons.upload_file_rounded,
            label: '导入文档为笔记',
            keywords: 'import pdf word docx txt markdown document',
            action: () => showDocumentImportDialog(context, appState: state),
          ),
          _Command(
            icon: Icons.movie_creation_outlined,
            label: '音视频转笔记',
            keywords: 'video audio media import transcribe',
            action: () => showMediaImportWizard(context),
          ),
          _Command(
            icon: Icons.open_in_full_rounded,
            label: '进入沉浸式 Agent 模式',
            hint: '⌘⇧A',
            keywords: 'immersive agent cici',
            action: () => state.setImmersive(true),
          ),
          _Command(
            icon: Icons.auto_awesome_rounded,
            label: '打开 Cici 助手',
            keywords: 'assistant chat ai',
            action: () => state.openAssistant(),
          ),
          _Command(
            icon: Icons.checklist_rounded,
            label: '任务与提醒',
            keywords: 'task todo reminder',
            action: () => state.setSection(AppSection.tasks),
          ),
          _Command(
            icon: Icons.bolt_rounded,
            label: '自动化',
            keywords: 'automation',
            action: () => state.setSection(AppSection.automations),
          ),
          _Command(
            icon: Icons.auto_awesome_outlined,
            label: '技能中心',
            keywords: 'skill',
            action: () => state.setSection(AppSection.skills),
          ),
          _Command(
            icon: Icons.extension_outlined,
            label: '扩展与插件',
            keywords: 'plugin extension mcp',
            action: () => state.setSection(AppSection.plugins),
          ),
          _Command(
            icon: Icons.psychology_alt_outlined,
            label: '记忆中心',
            keywords: 'memory',
            action: () => state.setSection(AppSection.memory),
          ),
          _Command(
            icon: Icons.settings_outlined,
            label: '设置',
            keywords: 'settings preference',
            action: () => state.setSection(AppSection.settings),
          ),
          _Command(
            icon: Icons.folder_copy_outlined,
            label: '分类管理',
            keywords: 'category folder organize',
            action: () => showCategoryManager(context, notes: widget.notes),
          ),
          _Command(
            icon: Icons.delete_outline_rounded,
            label: '打开回收站',
            keywords: 'trash delete',
            action: () {
              widget.notes.setFilter(NoteFilter.trash);
              state.setSection(AppSection.notes);
            },
          ),
        ].where((command) {
          final query = _commandQuery;
          if (query.isEmpty) return true;
          return command.label.toLowerCase().contains(query) ||
              command.keywords.contains(query);
        }).toList();

    // Free-form input is an instruction for Cici, not a search miss. Keep it as
    // the last row so exact command matches stay first, but any unmatched
    // sentence can still be executed with Enter.
    final freeText = agentPromptFromPaletteInput(_controller.text);
    if (!_commandOnly && freeText.isNotEmpty) {
      commands.add(
        _Command(
          icon: Icons.auto_awesome_rounded,
          label: '让 Cici 处理「$freeText」',
          description: '进入沉浸式 Agent 模式并开始执行',
          hint: '↵',
          keywords: '',
          action: () => _dispatchToAgent(state, freeText),
        ),
      );
    }
    return commands;
  }

  void _dispatchToAgent(AppState state, String text) {
    final prompt = agentPromptFromPaletteInput(text);
    if (prompt.isEmpty) return;
    state.setSection(AppSection.notes);
    state.setImmersive(true);
    widget.chat.setMode(AgentMode.agent);
    widget.chat.queuePrompt(prompt);
  }

  void _onChanged(String value) {
    setState(() => _selected = 0);
    _debounce?.cancel();
    if (value.trimLeft().startsWith('>')) {
      setState(() {
        _notes.clear();
        _searching = false;
      });
      return;
    }
    if (value.trim().isEmpty) {
      setState(() => _notes.clear());
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 220), () async {
      setState(() => _searching = true);
      final results = await AppScope.servicesOf(
        context,
      ).notes.list(query: value.trim(), limit: 8);
      if (!mounted) return;
      setState(() {
        _notes
          ..clear()
          ..addAll(results);
        _searching = false;
      });
    });
  }

  Future<void> _activate() async {
    final commands = _commands;
    if (_selected < commands.length) {
      final command = commands[_selected];
      Navigator.of(context).pop();
      await command.action();
      return;
    }
    final noteIndex = _selected - commands.length;
    if (noteIndex >= 0 && noteIndex < _notes.length) {
      final note = _notes[noteIndex];
      Navigator.of(context).pop();
      final state = AppScope.stateOf(context);
      state.setSection(AppSection.notes);
      await widget.notes.select(note.id);
      state.selectNote(note.id);
    }
  }

  void _move(int delta) {
    final max = _commands.length + _notes.length - 1;
    if (max < 0) return;
    setState(() => _selected = (_selected + delta).clamp(0, max));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final commands = _commands;
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.only(top: 90),
        child: Material(
          color: Colors.transparent,
          child: Container(
            width: 640,
            constraints: const BoxConstraints(maxHeight: 560),
            decoration: BoxDecoration(
              color: palette.surfaceElevated,
              borderRadius: BorderRadius.circular(AppTokens.radiusXL),
              border: Border.all(color: palette.border),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.22),
                  blurRadius: 40,
                  offset: const Offset(0, 18),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                  child: Row(
                    children: [
                      Icon(
                        Icons.search_rounded,
                        size: 20,
                        color: palette.textTertiary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Focus(
                          onKeyEvent: (node, event) {
                            if (event is! KeyDownEvent) {
                              return KeyEventResult.ignored;
                            }
                            if (event.logicalKey ==
                                LogicalKeyboardKey.arrowDown) {
                              _move(1);
                              return KeyEventResult.handled;
                            }
                            if (event.logicalKey ==
                                LogicalKeyboardKey.arrowUp) {
                              _move(-1);
                              return KeyEventResult.handled;
                            }
                            if (event.logicalKey == LogicalKeyboardKey.enter) {
                              _activate();
                              return KeyEventResult.handled;
                            }
                            if (event.logicalKey == LogicalKeyboardKey.escape) {
                              Navigator.of(context).pop();
                              return KeyEventResult.handled;
                            }
                            return KeyEventResult.ignored;
                          },
                          child: TextField(
                            controller: _controller,
                            focusNode: _focus,
                            autofocus: true,
                            onChanged: _onChanged,
                            style: theme.textTheme.bodyLarge,
                            decoration: InputDecoration(
                              hintText: context.tr(
                                _commandOnly
                                    ? '输入命令名，例如「新建」「设置」…'
                                    : '搜索笔记，或直接输入问题交给 Cici…',
                              ),
                              filled: false,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              contentPadding: EdgeInsets.zero,
                              hintStyle: theme.textTheme.bodyLarge?.copyWith(
                                color: palette.textTertiary,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (_searching)
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 1.6),
                        ),
                    ],
                  ),
                ),
                Divider(height: 1, color: palette.border),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    children: [
                      if (_controller.text.trim().isEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
                          child: Row(
                            children: [
                              Icon(
                                Icons.lightbulb_outline_rounded,
                                size: 13,
                                color: palette.textTertiary,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '输入关键词搜索笔记；直接提问交给 Cici；输入 > 只筛选命令。',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: palette.textTertiary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (commands.isNotEmpty) ...[
                        _sectionHeader(
                          context,
                          _commandOnly
                              ? '命令'
                              : _controller.text.isEmpty
                              ? '快捷操作'
                              : '操作',
                        ),
                        for (var i = 0; i < commands.length; i++)
                          _commandTile(
                            context,
                            command: commands[i],
                            selected: _selected == i,
                            onTap: () {
                              setState(() => _selected = i);
                              _activate();
                            },
                          ),
                      ],
                      if (_notes.isNotEmpty) ...[
                        _sectionHeader(context, '笔记'),
                        for (var i = 0; i < _notes.length; i++)
                          _noteTile(
                            context,
                            note: _notes[i],
                            selected: _selected == commands.length + i,
                            onTap: () {
                              setState(() => _selected = commands.length + i);
                              _activate();
                            },
                          ),
                      ],
                      if (commands.isEmpty && _notes.isEmpty && !_searching)
                        Padding(
                          padding: const EdgeInsets.all(28),
                          child: Center(
                            child: Text(
                              '没有找到结果',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: palette.textTertiary,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Divider(height: 1, color: palette.border),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      _hint(context, '↑↓', '选择'),
                      const SizedBox(width: 12),
                      _hint(context, '↵', '打开'),
                      const SizedBox(width: 12),
                      _hint(context, 'esc', '关闭'),
                      const SizedBox(width: 12),
                      _hint(context, '>', '命令模式'),
                      const Spacer(),
                      Text(
                        'OpenNote 命令面板',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: palette.textTertiary,
                          fontSize: 9.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: context.palette.textTertiary,
          letterSpacing: 0.7,
        ),
      ),
    );
  }

  Widget _commandTile(
    BuildContext context, {
    required _Command command,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final palette = context.palette;
    return InkWell(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? palette.brandSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(AppTokens.radiusSM),
        ),
        child: Row(
          children: [
            Icon(
              command.icon,
              size: 16,
              color: selected ? palette.brandStrong : palette.textSecondary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    command.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: selected
                          ? palette.brandStrong
                          : palette.textPrimary,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  if (command.description != null)
                    Text(
                      command.description!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.textTertiary,
                        fontSize: 9.5,
                      ),
                    ),
                ],
              ),
            ),
            if (command.hint != null)
              Text(
                command.hint!,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: palette.textTertiary,
                  fontSize: 10,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _noteTile(
    BuildContext context, {
    required NoteSummary note,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final palette = context.palette;
    return InkWell(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? palette.brandSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(AppTokens.radiusSM),
        ),
        child: Row(
          children: [
            Icon(
              Icons.description_outlined,
              size: 16,
              color: selected ? palette.brandStrong : palette.textTertiary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    note.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: selected
                          ? palette.brandStrong
                          : palette.textPrimary,
                    ),
                  ),
                  if (note.preview.isNotEmpty)
                    Text(
                      note.preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.textTertiary,
                      ),
                    ),
                ],
              ),
            ),
            Text(
              Formats.relativeTime(note.updatedAt),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: palette.textTertiary,
                fontSize: 9.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _hint(BuildContext context, String key, String label) {
    final palette = context.palette;
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          decoration: BoxDecoration(
            color: palette.surfaceSunken,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: palette.border),
          ),
          child: Text(
            key,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: palette.textTertiary,
              fontSize: 9,
            ),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: palette.textTertiary,
            fontSize: 9,
          ),
        ),
      ],
    );
  }
}

class _Command {
  const _Command({
    required this.icon,
    required this.label,
    required this.action,
    this.keywords = '',
    this.hint,
    this.description,
  });

  final IconData icon;
  final String label;
  final String keywords;
  final String? hint;
  final String? description;
  final FutureOr<void> Function() action;
}
