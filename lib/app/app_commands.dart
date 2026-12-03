// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/foundation.dart';

/// Commands that originate outside the widget tree (the tray menu, the Dock
/// reopen handler or the single-instance forwarder) and need the shell to
/// react once it is mounted.
///
/// The tray can be used before the first frame has painted, so commands are
/// kept as a small pending value instead of being dropped when no listener is
/// attached yet.
enum AppCommand { showMain, openCici }

class AppCommands extends ChangeNotifier {
  AppCommand? _pending;

  AppCommand? get pending => _pending;

  void emit(AppCommand command) {
    _pending = command;
    notifyListeners();
  }

  /// Removes and returns the next command. The shell calls this from its
  /// listener so one emit is handled exactly once.
  AppCommand? take() {
    final command = _pending;
    _pending = null;
    return command;
  }
}
