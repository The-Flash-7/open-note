// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:io';

import 'package:path/path.dart' as p;

/// Where exported files land.
///
/// The app's own `exports` folder is an implementation detail nobody finds in a
/// file manager; the system Downloads folder is where people look first. A
/// folder chosen in settings wins, then Downloads, and the app folder stays as
/// the last resort (mobile sandboxes, or a host without a home directory).
class ExportLocation {
  const ExportLocation._();

  /// `~/Downloads` on macOS and Linux, `%USERPROFILE%\Downloads` on Windows.
  static Directory? get downloads {
    final home =
        Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        '';
    if (home.trim().isEmpty) return null;
    return Directory(p.join(home, 'Downloads'));
  }

  /// Resolves the configured folder, falling back to Downloads and then to
  /// [fallback] (the app's own exports directory).
  static Directory resolve(String configured, {Directory? fallback}) {
    final path = configured.trim();
    if (path.isNotEmpty) return Directory(path);
    return downloads ?? fallback ?? Directory.systemTemp;
  }

  /// True when the user has not overridden the location, i.e. exports go to
  /// Downloads.
  static bool isDefault(String configured) => configured.trim().isEmpty;
}
