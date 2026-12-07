// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/core/window_size.dart';

void main() {
  test('every desktop platform starts at 1100x720', () {
    expect(initialWindowSizeFor(const Size(1920, 1040)), const Size(1100, 720));
    expect(preferredWindowSize(), const Size(1100, 720));
  });

  test('1366x768 work areas shrink below the taskbar', () {
    final size = initialWindowSizeFor(const Size(1366, 728));
    expect(size.width, 1100);
    expect(size.height, 664);
  });

  test('tiny or invalid work areas still return a usable window', () {
    expect(initialWindowSizeFor(Size.zero), const Size(1100, 720));
    final size = initialWindowSizeFor(const Size(800, 560));
    expect(size.width, greaterThanOrEqualTo(720));
    expect(size.height, greaterThanOrEqualTo(520));
  });

  test('remembered bounds are restored on the same display', () {
    const saved = Rect.fromLTWH(120, 80, 1200, 800);
    final restored = clampWindowBounds(saved, [
      const Rect.fromLTWH(0, 0, 1920, 1080),
    ]);
    expect(restored, saved);
  });

  test('remembered bounds are clamped into the visible work area', () {
    const saved = Rect.fromLTWH(1800, 900, 1200, 800);
    final restored = clampWindowBounds(saved, [
      const Rect.fromLTWH(0, 25, 1920, 1055),
    ]);
    expect(restored, isNotNull);
    expect(restored!.right, lessThanOrEqualTo(1920));
    expect(restored.bottom, lessThanOrEqualTo(1080));
    expect(restored.width, 1200);
    expect(restored.height, 800);
  });

  test('bounds on a disconnected display fall back to the default', () {
    const saved = Rect.fromLTWH(-3000, 200, 1200, 800);
    final restored = clampWindowBounds(saved, [
      const Rect.fromLTWH(0, 25, 1920, 1055),
    ]);
    expect(restored, isNull);
  });

  test('invalid remembered bounds are ignored', () {
    expect(
      clampWindowBounds(const Rect.fromLTWH(0, 0, 0, 0), [
        const Rect.fromLTWH(0, 0, 1920, 1080),
      ]),
      isNull,
    );
  });
}
