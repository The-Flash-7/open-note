// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/material.dart' hide Text;

import '../../app/app_state.dart';
import '../assistant/chat_controller.dart';
import '../automation/automations_page.dart';
import '../memory/memory_page.dart';
import '../notes/notes_controller.dart';
import '../notes/notes_workspace.dart';
import '../plugins/plugins_page.dart';
import '../settings/settings_page.dart';
import '../skills/skills_page.dart';
import '../tasks/tasks_page.dart';

/// Implemented by section pages that can reload quietly when the user comes
/// back to them. The reload must keep the current rows on screen: the page is
/// remounted only once per session, so a spinner on every visit reads as a
/// flicker.
abstract interface class SectionRefreshable {
  void refreshSection();
}

/// Hosts the main sections.
///
/// Sections used to be a bare `switch`: every visit disposed the page, cleared
/// its list and showed a spinner until the database answered, which is the
/// flash reported on 任务 / 自动化 / 技能 / 扩展 / 记忆. The visited pages now
/// stay mounted (offstage, so they cost no layout) and refresh in place when
/// they are shown again.
class SectionBody extends StatefulWidget {
  const SectionBody({
    super.key,
    required this.state,
    required this.notes,
    required this.chat,
  });

  final AppState state;
  final NotesController notes;
  final ChatController chat;

  @override
  State<SectionBody> createState() => _SectionBodyState();
}

class _SectionBodyState extends State<SectionBody> {
  /// Pages that keep their state. The note workspace is deliberately not in
  /// this set: it owns the editor and is rebuilt from scratch on purpose.
  static const _kept = <AppSection>{
    AppSection.tasks,
    AppSection.automations,
    AppSection.skills,
    AppSection.plugins,
    AppSection.memory,
  };

  final Map<AppSection, GlobalKey> _keys = {};
  final Map<AppSection, Widget> _pages = {};
  final Set<AppSection> _warm = {};
  AppSection? _shown;

  @override
  void initState() {
    super.initState();
    _shown = widget.state.section;
    if (_kept.contains(_shown)) _warm.add(_shown!);
  }

  @override
  void didUpdateWidget(covariant SectionBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    final section = widget.state.section;
    if (section == _shown) return;
    _shown = section;
    if (!_kept.contains(section)) return;
    _warm.add(section);
    // The page was already mounted, so didChangeDependencies will not fire
    // again; nudge it to pick up changes made elsewhere (for example a task
    // the agent created while the user was in the chat).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final refreshable =
          _keys[section]?.currentState as SectionRefreshable?;
      refreshable?.refreshSection();
    });
  }

  Widget _page(AppSection section) {
    return switch (section) {
      AppSection.notes => NotesWorkspace(
        notes: widget.notes,
        appState: widget.state,
        compact: false,
      ),
      AppSection.tasks => TasksPage(
        key: _keys.putIfAbsent(AppSection.tasks, GlobalKey.new),
        appState: widget.state,
      ),
      AppSection.automations => AutomationsPage(
        key: _keys.putIfAbsent(AppSection.automations, GlobalKey.new),
      ),
      AppSection.skills => SkillsPage(
        key: _keys.putIfAbsent(AppSection.skills, GlobalKey.new),
      ),
      AppSection.plugins => PluginsPage(
        key: _keys.putIfAbsent(AppSection.plugins, GlobalKey.new),
      ),
      AppSection.memory => MemoryPage(
        key: _keys.putIfAbsent(AppSection.memory, GlobalKey.new),
      ),
      AppSection.settings => SettingsPage(appState: widget.state),
    };
  }

  Widget _keptPage(AppSection section) {
    // Cache the widget instance: an identical instance short-circuits the
    // element update, so hidden pages do not rebuild on every shell frame.
    return _pages.putIfAbsent(section, () => _page(section));
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.state.section;
    if (_warm.isEmpty) return _page(current);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (!_kept.contains(current)) _page(current),
        for (final section in _warm)
          Offstage(
            offstage: section != current,
            child: TickerMode(
              enabled: section == current,
              child: _keptPage(section),
            ),
          ),
      ],
    );
  }
}
