// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:io';

import 'package:flutter/foundation.dart';

enum PlatformKind { macos, windows, linux, ios, android, web, unknown }

class PlatformInfo {
  const PlatformInfo(this.kind);

  final PlatformKind kind;

  /// Preview switch used on a macOS host to render the Windows/Linux window
  /// chrome (`OPENNOTE_DEV_CHROME`). Only the title bar and the virtual resize
  /// edges read it; window APIs always follow the real host platform.
  static PlatformKind? chromeOverride;

  factory PlatformInfo.detect() {
    if (kIsWeb) return const PlatformInfo(PlatformKind.web);
    if (Platform.isMacOS) return const PlatformInfo(PlatformKind.macos);
    if (Platform.isWindows) return const PlatformInfo(PlatformKind.windows);
    if (Platform.isLinux) return const PlatformInfo(PlatformKind.linux);
    if (Platform.isIOS) return const PlatformInfo(PlatformKind.ios);
    if (Platform.isAndroid) return const PlatformInfo(PlatformKind.android);
    return const PlatformInfo(PlatformKind.unknown);
  }

  bool get isWeb => kind == PlatformKind.web;

  bool get isDesktop => switch (kind) {
    PlatformKind.macos || PlatformKind.windows || PlatformKind.linux => true,
    _ => false,
  };

  bool get isMobile => switch (kind) {
    PlatformKind.ios || PlatformKind.android => true,
    _ => false,
  };

  bool get isApple => kind == PlatformKind.macos || kind == PlatformKind.ios;

  /// Platform whose window chrome is drawn. macOS keeps its native traffic
  /// lights while Windows and Linux are frameless with [WindowControls].
  PlatformKind get chromeKind => chromeOverride ?? kind;

  /// Whether the app draws its own minimise / maximise / close buttons.
  bool get drawsOwnWindowControls =>
      isDesktop &&
      (chromeKind == PlatformKind.windows ||
          chromeKind == PlatformKind.linux);

  bool get supportsWindowManager =>
      kind == PlatformKind.macos ||
      kind == PlatformKind.windows ||
      kind == PlatformKind.linux;

  bool get supportsWebView =>
      kind == PlatformKind.macos ||
      kind == PlatformKind.ios ||
      kind == PlatformKind.android;

  bool get supportsSystemCalendar =>
      kind == PlatformKind.macos ||
      kind == PlatformKind.ios ||
      kind == PlatformKind.android;

  String get key => kind.name;
}
