// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:math' as math;
import 'dart:ui';

/// Preferred first-run window size.
///
/// Every desktop platform starts at 1100x720: that is the size the three-pane
/// layout is designed around. Small displays are handled by
/// [initialWindowSizeFor], which caps the window to the available work area.
Size preferredWindowSize() => const Size(1100, 720);

/// Default first-run window size, capped to the display's work area.
///
/// A fixed size can be larger than the usable area on common 1366x768 laptops,
/// so the window opens partly below the taskbar. Shrink only when the work
/// area requires that.
Size initialWindowSizeFor(Size workArea) {
  final preferred = preferredWindowSize();
  if (workArea.width <= 0 || workArea.height <= 0) {
    return preferred;
  }
  final width = math.min(preferred.width, math.max(720.0, workArea.width - 48));
  final height = math.min(
    preferred.height,
    math.max(520.0, workArea.height - 64),
  );
  return Size(width, height);
}

/// Clamps a remembered window rectangle into one of the current work areas.
///
/// Window positions are saved in logical pixels, which do not change when the
/// app restarts, but they do become meaningless when the user unplugs the
/// monitor the window was on. If no work area contains a useful piece of the
/// saved rectangle, return null so the caller falls back to a centered default
/// window instead of restoring something off-screen.
Rect? clampWindowBounds(Rect saved, List<Rect> workAreas) {
  if (saved.width < 1 || saved.height < 1) return null;
  for (final area in workAreas) {
    if (area.width <= 0 || area.height <= 0) continue;
    final visible = saved.intersect(area);
    // Require enough of the title bar to be visible so the window can be
    // dragged back even when it was mostly off-screen.
    if (visible.width < 80 || visible.height < 40) continue;

    final width = math.min(saved.width, area.width);
    final height = math.min(saved.height, area.height);
    final maxLeft = math.max(area.left, area.right - width);
    final maxTop = math.max(area.top, area.bottom - height);
    final left = saved.left.clamp(area.left, maxLeft).toDouble();
    final top = saved.top.clamp(area.top, maxTop).toDouble();
    return Rect.fromLTWH(left, top, width, height);
  }
  return null;
}
