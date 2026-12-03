// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/material.dart';

import 'app_tokens.dart';

/// Semantic colors exposed through the theme so widgets never hardcode
/// brightness-specific values.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.canvas,
    required this.sidebar,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceSunken,
    required this.hover,
    required this.selected,
    required this.border,
    required this.borderStrong,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.noteText,
    required this.noteHeading,
    required this.noteStrong,
    required this.brand,
    required this.brandStrong,
    required this.brandSoft,
    required this.onBrand,
    required this.accent,
    required this.accentSoft,
    required this.success,
    required this.warning,
    required this.danger,
    required this.info,
    required this.codeBackground,
    required this.userBubble,
    required this.assistantBubble,
    required this.scrim,
    required this.focusRing,
    required this.toolCard,
  });

  final Color canvas;
  final Color sidebar;
  final Color surface;
  final Color surfaceElevated;
  final Color surfaceSunken;
  final Color hover;
  final Color selected;
  final Color border;
  final Color borderStrong;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;

  /// Long-form reading colours for the note editor and rendered Markdown.
  /// They are deliberately a touch softer than [textPrimary] in dark mode so
  /// a full page of prose does not glare.
  final Color noteText;
  final Color noteHeading;

  /// Emphasis inside long-form prose. Separate from [noteHeading] because a
  /// scrolled page full of pure-white bold words reads as glare in dark mode;
  /// this sits just above [noteText] and lets the weight do the work.
  final Color noteStrong;
  final Color brand;
  final Color brandStrong;
  final Color brandSoft;
  final Color onBrand;
  final Color accent;
  final Color accentSoft;
  final Color success;
  final Color warning;
  final Color danger;
  final Color info;
  final Color codeBackground;
  final Color userBubble;
  final Color assistantBubble;
  final Color scrim;
  final Color focusRing;
  final Color toolCard;

  static const light = AppPalette(
    canvas: Color(0xFFF6F8F7),
    sidebar: Color(0xFFFBFCFB),
    surface: AppTokens.white,
    surfaceElevated: AppTokens.white,
    surfaceSunken: AppTokens.slate50,
    hover: Color(0xFFF0F4F2),
    selected: AppTokens.emerald50,
    border: AppTokens.slate200,
    borderStrong: AppTokens.slate300,
    textPrimary: AppTokens.slate900,
    textSecondary: AppTokens.slate600,
    textTertiary: AppTokens.slate500,
    noteText: AppTokens.slate800,
    noteHeading: AppTokens.slate900,
    noteStrong: AppTokens.slate900,
    brand: AppTokens.emerald500,
    brandStrong: AppTokens.emerald600,
    brandSoft: AppTokens.emerald50,
    onBrand: AppTokens.white,
    accent: AppTokens.amber500,
    accentSoft: AppTokens.amber50,
    success: AppTokens.emerald600,
    warning: AppTokens.amber600,
    danger: AppTokens.red600,
    info: AppTokens.blue500,
    codeBackground: Color(0xFFF7F9F8),
    userBubble: AppTokens.emerald500,
    assistantBubble: AppTokens.white,
    scrim: Color(0x660F172A),
    focusRing: Color(0x3310B981),
    toolCard: Color(0xFFF8FAF9),
  );

  static const dark = AppPalette(
    canvas: Color(0xFF0A1120),
    sidebar: Color(0xFF0D1626),
    surface: Color(0xFF111B2E),
    surfaceElevated: Color(0xFF17233A),
    surfaceSunken: Color(0xFF0B1423),
    hover: Color(0xFF1A2740),
    selected: Color(0xFF11342C),
    border: Color(0xFF22314A),
    borderStrong: Color(0xFF31445F),
    textPrimary: Color(0xFFE8EEF6),
    textSecondary: Color(0xFFA6B6CB),
    textTertiary: Color(0xFF7C8DA5),
    noteText: Color(0xFFC7D2E0),
    noteHeading: Color(0xFFDCE4EF),
    noteStrong: Color(0xFFD3DDEA),
    brand: AppTokens.emerald400,
    brandStrong: AppTokens.emerald500,
    brandSoft: Color(0xFF0D2B24),
    onBrand: Color(0xFF062019),
    accent: AppTokens.amber400,
    accentSoft: Color(0xFF2A2110),
    success: AppTokens.emerald400,
    warning: AppTokens.amber400,
    danger: Color(0xFFF87171),
    info: Color(0xFF60A5FA),
    codeBackground: Color(0xFF0C1524),
    userBubble: AppTokens.emerald600,
    assistantBubble: Color(0xFF152238),
    scrim: Color(0x99050B16),
    focusRing: Color(0x5534D399),
    toolCard: Color(0xFF131F33),
  );

  Color riskColor(String risk) => switch (risk) {
    'high' => danger,
    'medium' => warning,
    _ => success,
  };

  @override
  AppPalette copyWith({
    Color? canvas,
    Color? sidebar,
    Color? surface,
    Color? surfaceElevated,
    Color? surfaceSunken,
    Color? hover,
    Color? selected,
    Color? border,
    Color? borderStrong,
    Color? textPrimary,
    Color? textSecondary,
    Color? textTertiary,
    Color? noteText,
    Color? noteHeading,
    Color? noteStrong,
    Color? brand,
    Color? brandStrong,
    Color? brandSoft,
    Color? onBrand,
    Color? accent,
    Color? accentSoft,
    Color? success,
    Color? warning,
    Color? danger,
    Color? info,
    Color? codeBackground,
    Color? userBubble,
    Color? assistantBubble,
    Color? scrim,
    Color? focusRing,
    Color? toolCard,
  }) {
    return AppPalette(
      canvas: canvas ?? this.canvas,
      sidebar: sidebar ?? this.sidebar,
      surface: surface ?? this.surface,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfaceSunken: surfaceSunken ?? this.surfaceSunken,
      hover: hover ?? this.hover,
      selected: selected ?? this.selected,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textTertiary: textTertiary ?? this.textTertiary,
      noteText: noteText ?? this.noteText,
      noteHeading: noteHeading ?? this.noteHeading,
      noteStrong: noteStrong ?? this.noteStrong,
      brand: brand ?? this.brand,
      brandStrong: brandStrong ?? this.brandStrong,
      brandSoft: brandSoft ?? this.brandSoft,
      onBrand: onBrand ?? this.onBrand,
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      info: info ?? this.info,
      codeBackground: codeBackground ?? this.codeBackground,
      userBubble: userBubble ?? this.userBubble,
      assistantBubble: assistantBubble ?? this.assistantBubble,
      scrim: scrim ?? this.scrim,
      focusRing: focusRing ?? this.focusRing,
      toolCard: toolCard ?? this.toolCard,
    );
  }

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppPalette(
      canvas: c(canvas, other.canvas),
      sidebar: c(sidebar, other.sidebar),
      surface: c(surface, other.surface),
      surfaceElevated: c(surfaceElevated, other.surfaceElevated),
      surfaceSunken: c(surfaceSunken, other.surfaceSunken),
      hover: c(hover, other.hover),
      selected: c(selected, other.selected),
      border: c(border, other.border),
      borderStrong: c(borderStrong, other.borderStrong),
      textPrimary: c(textPrimary, other.textPrimary),
      textSecondary: c(textSecondary, other.textSecondary),
      textTertiary: c(textTertiary, other.textTertiary),
      noteText: c(noteText, other.noteText),
      noteHeading: c(noteHeading, other.noteHeading),
      noteStrong: c(noteStrong, other.noteStrong),
      brand: c(brand, other.brand),
      brandStrong: c(brandStrong, other.brandStrong),
      brandSoft: c(brandSoft, other.brandSoft),
      onBrand: c(onBrand, other.onBrand),
      accent: c(accent, other.accent),
      accentSoft: c(accentSoft, other.accentSoft),
      success: c(success, other.success),
      warning: c(warning, other.warning),
      danger: c(danger, other.danger),
      info: c(info, other.info),
      codeBackground: c(codeBackground, other.codeBackground),
      userBubble: c(userBubble, other.userBubble),
      assistantBubble: c(assistantBubble, other.assistantBubble),
      scrim: c(scrim, other.scrim),
      focusRing: c(focusRing, other.focusRing),
      toolCard: c(toolCard, other.toolCard),
    );
  }
}

extension AppPaletteX on BuildContext {
  AppPalette get palette => Theme.of(this).extension<AppPalette>()!;
}
