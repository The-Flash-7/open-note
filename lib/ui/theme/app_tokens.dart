// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/material.dart';

/// OpenNote's visual language: emerald + amber + slate.
/// The original palette is preserved; the scales, radii and elevations are
/// refined for a calmer, more premium surface hierarchy.
class AppTokens {
  AppTokens._();

  // Brand — emerald
  static const emerald50 = Color(0xFFECFDF5);
  static const emerald100 = Color(0xFFD1FAE5);
  static const emerald200 = Color(0xFFA7F3D0);
  static const emerald300 = Color(0xFF6EE7B7);
  static const emerald400 = Color(0xFF34D399);
  static const emerald500 = Color(0xFF10B981);
  static const emerald600 = Color(0xFF059669);
  static const emerald700 = Color(0xFF047857);
  static const emerald800 = Color(0xFF065F46);
  static const emerald900 = Color(0xFF064E3B);

  // Accent — amber
  static const amber50 = Color(0xFFFFFBEB);
  static const amber100 = Color(0xFFFEF3C7);
  static const amber300 = Color(0xFFFCD34D);
  static const amber400 = Color(0xFFFBBF24);
  static const amber500 = Color(0xFFF59E0B);
  static const amber600 = Color(0xFFD97706);

  // Neutrals — slate with a hint of green in the light canvas
  static const slate50 = Color(0xFFF8FAF9);
  static const slate100 = Color(0xFFF1F5F4);
  static const slate200 = Color(0xFFE6ECEA);
  static const slate300 = Color(0xFFD3DCD9);
  static const slate400 = Color(0xFF94A3B8);
  static const slate500 = Color(0xFF64748B);
  static const slate600 = Color(0xFF475569);
  static const slate700 = Color(0xFF334155);
  static const slate800 = Color(0xFF1E293B);
  static const slate900 = Color(0xFF0F172A);
  static const slate950 = Color(0xFF080F1E);

  static const white = Color(0xFFFFFFFF);
  static const black = Color(0xFF000000);

  static const blue500 = Color(0xFF3B82F6);
  static const red500 = Color(0xFFEF4444);
  static const red600 = Color(0xFFDC2626);
  static const red50 = Color(0xFFFEF2F2);
  static const green500 = Color(0xFF22C55E);
  static const orange500 = Color(0xFFF97316);

  // 4-pt spacing scale
  static const space1 = 4.0;
  static const space2 = 8.0;
  static const space3 = 12.0;
  static const space4 = 16.0;
  static const space5 = 20.0;
  static const space6 = 24.0;
  static const space7 = 28.0;
  static const space8 = 32.0;
  static const space10 = 40.0;
  static const space12 = 48.0;
  static const space16 = 64.0;

  static const radiusXS = 6.0;
  static const radiusSM = 8.0;
  static const radiusMD = 12.0;
  static const radiusLG = 16.0;
  static const radiusXL = 20.0;
  static const radius2XL = 28.0;
  static const radiusFull = 999.0;

  static const iconXS = 14.0;
  static const iconSM = 16.0;
  static const iconMD = 20.0;
  static const iconLG = 24.0;
  static const iconXL = 32.0;

  static const navRailWidth = 76.0;
  static const noteListMin = 260.0;
  static const noteListDefault = 320.0;
  static const noteListMax = 420.0;
  static const assistantMin = 420.0;
  static const assistantDefault = 400.0;
  static const assistantMax = 560.0;

  /// Smallest the editor may get before the side panes give up width. Panes
  /// stop shrinking at [_editorMin] when the window is dragged to its minimum
  /// size, which keeps the desktop layout free of overflows.
  static const editorMin = 320.0;
  static const rightPanelMaxWidth = 520.0;
  static const contentMaxWidth = 860.0;

  static const breakpointCompact = 760.0;
  static const breakpointMedium = 1080.0;
  static const breakpointExpanded = 1440.0;

  static const motionFast = Duration(milliseconds: 120);
  static const motionNormal = Duration(milliseconds: 220);
  static const motionSlow = Duration(milliseconds: 360);
  static const motionImmersive = Duration(milliseconds: 420);

  /// Side panes (the Cici dock) open a little slower than a hover tint so the
  /// reveal reads as motion instead of a jump.
  static const motionPanel = Duration(milliseconds: 280);

  static const curveStandard = Curves.easeOutCubic;
  static const curveEmphasized = Curves.easeInOutCubicEmphasized;
  static const curveSpring = Curves.easeOutBack;

  static const fontFamily = 'NotoSansSC';
  static const monoFamily = 'JetBrainsMono';
}
