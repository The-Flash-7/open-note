// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../components/split_handle.dart';
import '../editor/editor_pane.dart';
import '../theme/app_tokens.dart';
import 'note_list_panel.dart';
import 'notes_controller.dart';

class NotesWorkspace extends StatefulWidget {
  const NotesWorkspace({
    super.key,
    required this.notes,
    required this.appState,
    required this.compact,
  });

  final NotesController notes;
  final AppState appState;
  final bool compact;

  @override
  State<NotesWorkspace> createState() => _NotesWorkspaceState();
}

class _NotesWorkspaceState extends State<NotesWorkspace> {
  bool _mobileEditorOpen = false;

  @override
  Widget build(BuildContext context) {
    if (widget.compact) {
      return AnimatedBuilder(
        animation: widget.notes,
        builder: (context, _) => AnimatedSwitcher(
          duration: AppTokens.motionNormal,
          child: _mobileEditorOpen && widget.notes.selected != null
              ? EditorPane(
                  key: const ValueKey('editor'),
                  notes: widget.notes,
                  appState: widget.appState,
                  compact: true,
                  onBack: () => setState(() => _mobileEditorOpen = false),
                )
              : NoteListPanel(
                  key: const ValueKey('list'),
                  controller: widget.notes,
                  appState: widget.appState,
                  onOpenNote: (_) => setState(() => _mobileEditorOpen = true),
                ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // The list keeps its configured width until the editor would drop
        // below its minimum, then it gives way. The stored width is never
        // changed here, so dragging the window wide again restores it.
        final listWidth = math.min(
          widget.appState.noteListWidth,
          math.max(
            AppTokens.noteListMin,
            constraints.maxWidth -
                AppTokens.editorMin -
                SplitHandle.defaultHitWidth,
          ),
        );
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: listWidth,
              child: NoteListPanel(
                controller: widget.notes,
                appState: widget.appState,
              ),
            ),
            SplitHandle(
              onDrag: (delta) => widget.appState.setNoteListWidth(
                widget.appState.noteListWidth + delta,
              ),
            ),
            Expanded(
              child: EditorPane(notes: widget.notes, appState: widget.appState),
            ),
          ],
        );
      },
    );
  }
}
