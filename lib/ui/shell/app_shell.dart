// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart' hide Text;
import '../components/app_shortcut_scope.dart';
import '../components/app_text.dart';
import 'package:flutter/services.dart';

import '../../app/app_commands.dart';
import '../../app/app_scope.dart';
import '../../app/app_state.dart';
import '../assistant/assistant_panel.dart';
import '../assistant/chat_controller.dart';
import '../components/announcement_prompt.dart';
import '../components/assistant_dock.dart';
import '../components/immersive_switcher.dart';
import '../components/split_handle.dart';
import '../components/update_prompt.dart';
import '../notes/category_manager.dart';
import '../notes/notes_controller.dart';
import '../media/media_import_wizard.dart';
import '../notes/document_import_dialog.dart';
import 'more_page.dart';
import '../notes/notes_workspace.dart';
import '../tasks/tasks_page.dart';
import 'section_body.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';
import 'app_nav_rail.dart';
import 'app_title_bar.dart';
import 'command_palette.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  NotesController? _notes;
  ChatController? _chat;
  AppCommands? _commands;
  bool _booted = false;
  bool _searchOpen = false;
  bool _creatingNote = false;

  @override
  void initState() {
    super.initState();
    // Shortcut dispatch through the focus tree is unreliable once focus lands
    // on a node outside the shell (dialogs, the window caption, a stale text
    // field). HardwareKeyboard receives every key the window gets, before
    // focus routing, so ⌘K/⌘N work no matter what currently has focus.
    HardwareKeyboard.instance.addHandler(_handleGlobalKey);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_booted) return;
    _booted = true;
    final services = AppScope.servicesOf(context);
    _notes = NotesController(services)..init();
    _chat = ChatController(services)..init();
    _commands = services.commands..addListener(_handleCommand);
    _handleCommand();
    services.warmUp();

    // Development-only smoke hooks. Compiled out of release builds.
    if (kDebugMode) {
      final devSection = Platform.environment['OPENNOTE_DEV_SECTION'];
      if (devSection != null) {
        final section = switch (devSection) {
          'tasks' => AppSection.tasks,
          'automations' => AppSection.automations,
          'skills' => AppSection.skills,
          'plugins' => AppSection.plugins,
          'memory' => AppSection.memory,
          'settings' => AppSection.settings,
          _ => AppSection.notes,
        };
        Timer(const Duration(milliseconds: 500), () {
          AppScope.stateOf(context).setSection(section);
        });
      }

      if (Platform.environment['OPENNOTE_DEV_MEDIA'] == '1') {
        Timer(const Duration(seconds: 2), () => showMediaImportWizard(context));
      }

      if (Platform.environment['OPENNOTE_DEV_CATEGORY'] == '1') {
        Timer(const Duration(seconds: 2), () {
          final notes = _notes;
          if (notes != null) showCategoryManager(context, notes: notes);
        });
      }

      final devPrompt = Platform.environment['OPENNOTE_DEV_PROMPT'];
      if (devPrompt != null && devPrompt.trim().isNotEmpty) {
        if (Platform.environment['OPENNOTE_DEV_IMMERSIVE'] == '1') {
          AppScope.stateOf(context).setImmersive(true);
        }
        Timer(const Duration(seconds: 2), () {
          _chat?.send(
            text: devPrompt,
            noteId: AppScope.stateOf(context).selectedNoteId,
          );
        });
      }
    }
  }

  void _handleCommand() {
    final command = _commands?.take();
    if (command == null || !mounted) return;
    if (command == AppCommand.openCici) {
      final state = AppScope.stateOf(context);
      state.setSection(AppSection.notes);
      state.openAssistant(immersive: true);
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleGlobalKey);
    _commands?.removeListener(_handleCommand);
    _notes?.dispose();
    _chat?.dispose();
    super.dispose();
  }

  /// Commands that must work regardless of which widget owns focus.
  bool _handleGlobalKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final keyboard = HardwareKeyboard.instance;
    final primary = keyboard.isMetaPressed || keyboard.isControlPressed;
    if (!primary || keyboard.isAltPressed) return false;
    if (keyboard.isShiftPressed) {
      if (event.logicalKey == LogicalKeyboardKey.keyA) {
        AppScope.stateOf(context).toggleImmersive();
        return true;
      }
      return false;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyK) {
      unawaited(_openSearch());
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyN) {
      unawaited(_newNote());
      return true;
    }
    return false;
  }

  Future<void> _openMediaImport() async {
    await showMediaImportWizard(context);
  }

  Future<void> _openDocumentImport() async {
    await showDocumentImportDialog(
      context,
      appState: AppScope.stateOf(context),
    );
  }

  Future<void> _newNote() async {
    final notes = _notes;
    if (notes == null || _creatingNote) return;
    _creatingNote = true;
    try {
      final note = await notes.create();
      if (!mounted) return;
      final state = AppScope.stateOf(context);
      state.setSection(AppSection.notes);
      if (note != null) state.selectNote(note.id);
    } finally {
      _creatingNote = false;
    }
  }

  Future<void> _openSearch() async {
    final notes = _notes;
    final chat = _chat;
    if (notes == null || chat == null || _searchOpen) return;
    _searchOpen = true;
    try {
      await showCommandPalette(context, notes: notes, chat: chat);
    } finally {
      _searchOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final notes = _notes;
    final chat = _chat;
    if (notes == null || chat == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final state = AppScope.stateOf(context);
    return AppShortcutScope(
      // Global shortcuts are dispatched by the HardwareKeyboard handler in
      // initState. Binding the same keys here too made one key press run both
      // handlers: ⌘N created two blank notes and ⌘⇧A toggled immersive twice.
      bindings: const {},
      debugLabel: 'open-note-shortcuts',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 760;
          final content = compact
              ? _buildMobile(context, notes, chat, state)
              : _buildDesktop(context, notes, chat, state);
          return Stack(
            fit: StackFit.expand,
            children: [
              content,
              _updatePrompt(context, state, constraints, compact: compact),
            ],
          );
        },
      ),
    );
  }

  Widget _updatePrompt(
    BuildContext context,
    AppState state,
    BoxConstraints constraints, {
    required bool compact,
  }) {
    final updates = state.services.updates;
    final reduceMotion = state.services.settings.settings.reduceMotion;
    final cardWidth = math.min(380.0, constraints.maxWidth - 28);
    // Keep the card out of the Cici dock when it is open: a notification that
    // covers the composer is worse than one tucked into the workspace corner.
    final panelInset = !compact && state.assistantOpen && !state.immersive
        ? state.assistantWidth + 24.0
        : 18.0;
    final right = math.min(
      panelInset,
      math.max(12.0, constraints.maxWidth - cardWidth - 84),
    );
    return Positioned(
      top: compact ? 10 : 58,
      right: right,
      child: SafeArea(
        child: AnimatedBuilder(
          animation: updates,
          builder: (context, _) {
            final release = updates.release;
            final announcement = updates.currentAnnouncement;
            return AnimatedSwitcher(
              duration: reduceMotion ? Duration.zero : AppTokens.motionNormal,
              switchInCurve: AppTokens.curveStandard,
              switchOutCurve: AppTokens.curveStandard,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, -0.06),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              ),
              child: announcement != null
                  ? SizedBox(
                      key: ValueKey(
                        'announcement-prompt-${announcement.acknowledgementKey}',
                      ),
                      width: cardWidth,
                      child: AnnouncementPromptCard(updates: updates),
                    )
                  : updates.showUpdatePrompt && release != null
                  ? SizedBox(
                      key: ValueKey('update-prompt-${release.version}'),
                      width: cardWidth,
                      child: UpdatePromptCard(updates: updates),
                    )
                  : const SizedBox.shrink(key: ValueKey('no-update-prompt')),
            );
          },
        ),
      ),
    );
  }

  Widget _buildDesktop(
    BuildContext context,
    NotesController notes,
    ChatController chat,
    AppState state,
  ) {
    final reduceMotion = state.services.settings.settings.reduceMotion;
    // Immersive mode hands the whole body to Cici. The panel slides in over the
    // workspace (and back out) instead of replacing it in one frame, so the
    // note underneath survives the switch and is revealed exactly as left.
    final immersive = state.immersive && state.assistantOpen;
    return Scaffold(
      body: Column(
        children: [
          AppTitleBar(
            onSearch: () => unawaited(_openSearch()),
            onNewNote: _newNote,
            onImportMedia: _openMediaImport,
            onImportDocument: _openDocumentImport,
          ),
          Expanded(
            child: ImmersiveSwitcher(
              immersive: immersive,
              duration: AppTokens.motionImmersive,
              reduceMotion: reduceMotion,
              workspace: _buildWorkspace(
                context,
                notes,
                chat,
                state,
                reduceMotion,
                immersive,
              ),
              immersiveChild: AssistantPanel(
                chat: chat,
                notes: notes,
                appState: state,
                immersive: true,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWorkspace(
    BuildContext context,
    NotesController notes,
    ChatController chat,
    AppState state,
    bool reduceMotion,
    bool immersive,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Give the editor its minimum width back before the assistant
        // panel is allowed to squeeze it, so the window can be dragged
        // down to its minimum size without overflowing.
        final roomForAssistant =
            constraints.maxWidth -
            AppTokens.navRailWidth -
            AppTokens.noteListMin -
            AppTokens.editorMin -
            SplitHandle.defaultHitWidth * 2;
        final assistantWidth = math.min(
          state.assistantWidth,
          math.max(AppTokens.assistantMin, roomForAssistant),
        );
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppNavRail(onOpenAssistant: () => state.openAssistant()),
            Expanded(child: _sectionBody(context, notes, chat, state)),
            AssistantDock(
              open: state.assistantOpen,
              width: assistantWidth + SplitHandle.defaultHitWidth,
              reduceMotion: reduceMotion,
              child: Row(
                children: [
                  SplitHandle(
                    invert: true,
                    onDrag: (delta) =>
                        state.setAssistantWidth(state.assistantWidth + delta),
                  ),
                  SizedBox(
                    width: assistantWidth,
                    child: AssistantPanel(
                      chat: chat,
                      notes: notes,
                      appState: state,
                      active: !immersive,
                      onClose: state.closeAssistant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildMobile(
    BuildContext context,
    NotesController notes,
    ChatController chat,
    AppState state,
  ) {
    final tab = state.mobileTab;
    final body = switch (tab) {
      0 => NotesWorkspace(notes: notes, appState: state, compact: true),
      1 => TasksPage(appState: state),
      2 => AssistantPanel(
        chat: chat,
        notes: notes,
        appState: state,
        immersive: true,
        compact: true,
      ),
      _ => MorePage(appState: state),
    };
    return Scaffold(
      body: SafeArea(child: body),
      bottomNavigationBar: _MobileNav(
        selected: tab,
        onSelect: (index) {
          state.setMobileTab(index);
          if (index == 2) state.openAssistant();
        },
      ),
    );
  }

  Widget _sectionBody(
    BuildContext context,
    NotesController notes,
    ChatController chat,
    AppState state,
  ) {
    return SectionBody(state: state, notes: notes, chat: chat);
  }
}

class _MobileNav extends StatelessWidget {
  const _MobileNav({required this.selected, required this.onSelect});
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final updates = AppScope.servicesOf(context).updates;
    final items = [
      (icon: Icons.sticky_note_2_outlined, label: '笔记'),
      (icon: Icons.checklist_rounded, label: '任务'),
      (icon: Icons.auto_awesome_rounded, label: 'Cici'),
      (icon: Icons.apps_rounded, label: '更多'),
    ];
    return AnimatedBuilder(
      animation: updates,
      builder: (context, _) => Container(
        decoration: BoxDecoration(
          color: palette.sidebar,
          border: Border(top: BorderSide(color: palette.border)),
        ),
        child: SafeArea(
          top: false,
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: InkWell(
                    onTap: () => onSelect(i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Icon(
                                items[i].icon,
                                size: 21,
                                color: selected == i
                                    ? palette.brandStrong
                                    : palette.textTertiary,
                              ),
                              if (i == 3 && updates.hasPendingUpdate)
                                Positioned(
                                  top: -2,
                                  right: -4,
                                  child: UpdateDot(
                                    size: 8,
                                    ringColor: palette.sidebar,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            items[i].label,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  fontSize: 9.5,
                                  color: selected == i
                                      ? palette.brandStrong
                                      : palette.textTertiary,
                                  fontWeight: selected == i
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
