// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/widgets.dart';

/// App-wide shortcuts that keep working after focus is lost.
///
/// A bare `CallbackShortcuts` + `Focus(autofocus: true)` only receives keys
/// while the focused node is inside that `Focus`. Switching notes disposes the
/// editor's `TextField` (and its focus node), after which Flutter falls back to
/// the root scope — above the shortcut widget. ⌘K then did nothing until the
/// user clicked another editable field.
///
/// This widget owns a `FocusScope` instead and pulls focus back to it whenever
/// nothing is focused. Dialogs and menus set their own scope, so they are not
/// disturbed: the restore only runs when the primary focus is null or the root
/// scope.
class AppShortcutScope extends StatefulWidget {
  const AppShortcutScope({
    super.key,
    required this.bindings,
    required this.child,
    this.debugLabel = 'app-shortcuts',
  });

  final Map<ShortcutActivator, VoidCallback> bindings;
  final Widget child;
  final String debugLabel;

  @override
  State<AppShortcutScope> createState() => _AppShortcutScopeState();
}

class _AppShortcutScopeState extends State<AppShortcutScope> {
  late final FocusScopeNode _scope = FocusScopeNode(
    debugLabel: widget.debugLabel,
  );
  bool _restoreScheduled = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocusChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _restoreIfIdle());
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocusChanged);
    _scope.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null || primary == FocusManager.instance.rootScope) {
      _restoreIfIdle();
    }
  }

  void _restoreIfIdle() {
    if (!mounted || _restoreScheduled) return;
    _restoreScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _restoreScheduled = false;
      if (!mounted || !_scope.canRequestFocus) return;
      final primary = FocusManager.instance.primaryFocus;
      if (primary == null || primary == FocusManager.instance.rootScope) {
        _scope.requestFocus();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: widget.bindings,
      child: FocusScope(node: _scope, autofocus: true, child: widget.child),
    );
  }
}
