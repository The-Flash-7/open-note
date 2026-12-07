// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/app/app_commands.dart';
import 'package:open_note/services/desktop/panel_protocol.dart';

void main() {
  test('a tray command survives until the shell consumes it', () {
    final commands = AppCommands();
    commands.emit(AppCommand.openCici);
    expect(commands.pending, AppCommand.openCici);
    expect(commands.take(), AppCommand.openCici);
    expect(commands.take(), isNull);
    commands.dispose();
  });

  test('a running capture opens its own panel, recording first', () {
    expect(
      trayActiveCaptureMode(recording: true, speech: true),
      TrayPanelMode.recording,
    );
    expect(
      trayActiveCaptureMode(recording: false, speech: true),
      TrayPanelMode.realtime,
    );
    expect(trayActiveCaptureMode(recording: false, speech: false), isNull);
  });

  test('panel modes round-trip through their persisted names', () {
    for (final mode in TrayPanelMode.values) {
      expect(trayPanelModeFromName(mode.name), mode);
      expect(trayPanelWidth(mode), greaterThan(300));
      expect(trayPanelHeight(mode), greaterThanOrEqualTo(300));
    }
  });

  test('the popover caret sits under the tray icon', () {
    const frame = Rect.fromLTWH(0, 0, 1440, 900);
    final anchor = Rect.fromLTWH(900, 0, 24, 24);
    final position = trayPanelPositionFor(
      mode: TrayPanelMode.quickCapture,
      anchor: anchor,
      visibleFrame: frame,
    );
    expect(
      position.dx + trayPanelWindowWidth(TrayPanelMode.quickCapture) / 2,
      closeTo(anchor.center.dx, 0.01),
    );
    expect(position.dy, anchor.bottom + 2);
  });

  test('Windows/Linux panels drop the caret and open above a bottom tray', () {
    const frame = Rect.fromLTWH(0, 0, 1440, 900);
    const anchor = Rect.fromLTWH(1400, 860, 24, 24);
    final height = trayPanelWindowHeight(
      TrayPanelMode.quickCapture,
      showCaret: false,
    );
    expect(height, trayPanelHeight(TrayPanelMode.quickCapture) + 1);
    final position = trayPanelPositionFor(
      mode: TrayPanelMode.quickCapture,
      anchor: anchor,
      visibleFrame: frame,
      showCaret: false,
      preferAbove: true,
    );
    expect(position.dy + height, anchor.top - 8);
  });

  test('a top taskbar falls back to opening below the tray icon', () {
    const frame = Rect.fromLTWH(0, 0, 1440, 900);
    const anchor = Rect.fromLTWH(600, 0, 24, 24);
    final position = trayPanelPositionFor(
      mode: TrayPanelMode.quickCapture,
      anchor: anchor,
      visibleFrame: frame,
      showCaret: false,
      preferAbove: true,
    );
    expect(position.dy, anchor.bottom + 8);
  });

  test('the popover is clamped inside the visible screen', () {
    const frame = Rect.fromLTWH(0, 0, 1440, 900);
    final anchor = Rect.fromLTWH(1430, 0, 24, 24);
    final position = trayPanelPositionFor(
      mode: TrayPanelMode.realtime,
      anchor: anchor,
      visibleFrame: frame,
    );
    expect(
      position.dx,
      lessThanOrEqualTo(
        frame.right - trayPanelWindowWidth(TrayPanelMode.realtime) - 8,
      ),
    );
    expect(position.dx, greaterThanOrEqualTo(frame.left + 8));
  });
}
