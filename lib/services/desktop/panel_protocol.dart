// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:ui';

/// The four tray panels. The enum is shared by the main engine (which owns the
/// services) and the small secondary window (which only draws the UI).
enum TrayPanelMode { quickCapture, mediaImport, recording, realtime }

/// The capture panel a tray click should reveal. Recording wins when both are
/// somehow active because it owns the live microphone.
TrayPanelMode? trayActiveCaptureMode({
  required bool recording,
  required bool speech,
}) {
  if (recording) return TrayPanelMode.recording;
  if (speech) return TrayPanelMode.realtime;
  return null;
}

TrayPanelMode trayPanelModeFromName(String? value) {
  return TrayPanelMode.values.firstWhere(
    (mode) => mode.name == value,
    orElse: () => TrayPanelMode.quickCapture,
  );
}

String trayPanelModeTitle(TrayPanelMode mode) => switch (mode) {
  TrayPanelMode.quickCapture => '随手记',
  TrayPanelMode.mediaImport => '音视频转笔记',
  TrayPanelMode.recording => '录音转笔记',
  TrayPanelMode.realtime => '实时转录',
};

/// Size of the visible card, not the native window. The window adds a small
/// transparent apron for the caret; the card sits almost flush with the
/// native window so there is no wide halo around it.
double trayPanelWidth(TrayPanelMode mode) => switch (mode) {
  TrayPanelMode.quickCapture => 460,
  TrayPanelMode.mediaImport => 540,
  TrayPanelMode.recording => 460,
  TrayPanelMode.realtime => 560,
};

double trayPanelHeight(TrayPanelMode mode) => switch (mode) {
  TrayPanelMode.quickCapture => 390,
  TrayPanelMode.mediaImport => 460,
  TrayPanelMode.recording => 410,
  TrayPanelMode.realtime => 320,
};

/// The caret points at the menu-bar icon. Everything below it is the rounded
/// card, which is what the user perceives as "the floating panel".
const double trayPanelCaretHeight = 12;
const double trayPanelSideApron = 1;
const double trayPanelBottomApron = 1;

double trayPanelWindowWidth(TrayPanelMode mode) =>
    trayPanelWidth(mode) + trayPanelSideApron * 2;

/// Only the macOS menu bar uses a caret. Windows' notification area and
/// Linux's status notifier open a plain card, so reserving 12px above the
/// card there leaves a visible transparent notch above the panel.
double trayPanelWindowHeight(TrayPanelMode mode, {bool showCaret = true}) =>
    trayPanelHeight(mode) +
    (showCaret ? trayPanelCaretHeight : 0) +
    trayPanelBottomApron;

/// Places the caret directly under the centre of the status item. The result
/// is in the same top-left screen coordinates used by window_manager.
Offset trayPanelPositionFor({
  required TrayPanelMode mode,
  required Rect anchor,
  Rect? visibleFrame,
  bool showCaret = true,
  bool preferAbove = false,
}) {
  final width = trayPanelWindowWidth(mode);
  final height = trayPanelWindowHeight(mode, showCaret: showCaret);
  final gap = showCaret ? 2.0 : 8.0;
  // Without a real visible frame, only centre the caret. The panel window
  // clamps against the actual display once it is on screen; assuming 1440px
  // here would wrongly pull the popover away from a wide display's tray icon.
  final frame = visibleFrame ?? const Rect.fromLTWH(0, 0, 100000, 100000);
  final minX = frame.left + 8;
  final maxX = frame.right - width - 8;
  final minY = frame.top + (showCaret ? 4 : 8);
  final maxY = frame.bottom - height - 8;
  final centerX = anchor.center.dx - width / 2;
  final x = maxX >= minX ? centerX.clamp(minX, maxX) : frame.left;
  // A bottom taskbar has no room below its icon, so Windows/Linux panels open
  // above it. If the taskbar is at the top, the same request falls back below.
  final below = anchor.bottom + gap;
  final above = anchor.top - height - gap;
  final y = preferAbove && above >= minY ? above : below;
  return Offset(
    x.toDouble(),
    maxY >= minY ? y.clamp(minY, maxY).toDouble() : minY,
  );
}
