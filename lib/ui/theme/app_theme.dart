// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_palette.dart';
import 'app_tokens.dart';

class AppTheme {
  AppTheme._();

  static ThemeData light() => _build(Brightness.light, AppPalette.light);

  static ThemeData dark() => _build(Brightness.dark, AppPalette.dark);

  static ThemeData _build(Brightness brightness, AppPalette p) {
    final isDark = brightness == Brightness.dark;
    final scheme = ColorScheme(
      brightness: brightness,
      primary: p.brand,
      onPrimary: p.onBrand,
      primaryContainer: p.brandSoft,
      onPrimaryContainer: isDark ? AppTokens.emerald200 : AppTokens.emerald800,
      secondary: p.accent,
      onSecondary: isDark ? AppTokens.slate900 : AppTokens.white,
      secondaryContainer: p.accentSoft,
      onSecondaryContainer: isDark ? AppTokens.amber300 : AppTokens.amber600,
      tertiary: AppTokens.blue500,
      onTertiary: AppTokens.white,
      error: p.danger,
      onError: AppTokens.white,
      errorContainer: isDark ? const Color(0xFF3B1216) : AppTokens.red50,
      onErrorContainer: isDark ? const Color(0xFFFECACA) : AppTokens.red600,
      surface: p.surface,
      onSurface: p.textPrimary,
      surfaceContainerLowest: p.canvas,
      surfaceContainerLow: p.sidebar,
      surfaceContainer: p.surface,
      surfaceContainerHigh: p.surfaceElevated,
      surfaceContainerHighest: p.surfaceSunken,
      onSurfaceVariant: p.textSecondary,
      outline: p.border,
      outlineVariant: p.borderStrong,
      shadow: isDark ? const Color(0x66000000) : const Color(0x140F172A),
      scrim: p.scrim,
      inverseSurface: isDark ? AppTokens.slate100 : AppTokens.slate900,
      onInverseSurface: isDark ? AppTokens.slate900 : AppTokens.white,
      inversePrimary: isDark ? AppTokens.emerald700 : AppTokens.emerald300,
    );

    final textTheme = _textTheme(p, scheme);

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: AppTokens.fontFamily,
      textTheme: textTheme,
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      splashFactory: InkSparkle.splashFactory,
      scaffoldBackgroundColor: p.canvas,
      canvasColor: p.surface,
      dividerColor: p.border,
      disabledColor: p.textTertiary.withValues(alpha: 0.5),
      extensions: [p],
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.linux: FadeUpwardsPageTransitionsBuilder(),
        },
      ),
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        backgroundColor: p.canvas,
        foregroundColor: p.textPrimary,
        surfaceTintColor: Colors.transparent,
        systemOverlayStyle: isDark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w600,
          color: p.textPrimary,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: p.surface,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusLG),
          side: BorderSide(color: p.border),
        ),
      ),
      dialogTheme: DialogThemeData(
        elevation: 24,
        backgroundColor: p.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radius2XL),
          side: BorderSide(color: p.border),
        ),
        titleTextStyle: textTheme.headlineSmall,
        contentTextStyle: textTheme.bodyMedium,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: p.surfaceElevated,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        showDragHandle: true,
        dragHandleColor: p.borderStrong,
      ),
      popupMenuTheme: PopupMenuThemeData(
        elevation: 16,
        color: p.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        textStyle: textTheme.bodyMedium,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusMD),
          side: BorderSide(color: p.border),
        ),
      ),
      // Native-tooltip contrast comes from the surface + border + shadow rather
      // than flipping to a near-black slab: a dark bubble on a light page reads
      // as an error state, and the multi-line ones (token usage, citation
      // snippets) turned into a wall of white-on-black text.
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 500),
        constraints: const BoxConstraints(maxWidth: 320),
        decoration: BoxDecoration(
          color: p.surfaceElevated,
          borderRadius: BorderRadius.circular(AppTokens.radiusMD),
          border: Border.all(color: p.border),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.38 : 0.12),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        textStyle: textTheme.bodySmall?.copyWith(
          color: p.textPrimary,
          fontSize: 12,
          height: 1.5,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surfaceSunken,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppTokens.space3,
          vertical: AppTokens.space3,
        ),
        hintStyle: textTheme.bodyMedium?.copyWith(color: p.textTertiary),
        labelStyle: textTheme.bodyMedium?.copyWith(color: p.textSecondary),
        floatingLabelStyle: textTheme.bodySmall?.copyWith(color: p.brand),
        helperStyle: textTheme.bodySmall?.copyWith(color: p.textTertiary),
        errorStyle: textTheme.bodySmall?.copyWith(color: p.danger),
        prefixIconColor: p.textTertiary,
        suffixIconColor: p.textTertiary,
        border: _border(p.border),
        enabledBorder: _border(p.border),
        focusedBorder: _border(p.brand, width: 1.4),
        errorBorder: _border(p.danger),
        focusedErrorBorder: _border(p.danger, width: 1.4),
        disabledBorder: _border(p.border.withValues(alpha: 0.5)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.brand,
          foregroundColor: p.onBrand,
          disabledBackgroundColor: p.border,
          disabledForegroundColor: p.textTertiary,
          elevation: 0,
          minimumSize: const Size(64, 38),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTokens.radiusMD),
          ),
          textStyle: textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
            color: p.onBrand,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.textPrimary,
          backgroundColor: p.surface,
          side: BorderSide(color: p.borderStrong),
          minimumSize: const Size(64, 38),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTokens.radiusMD),
          ),
          textStyle: textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
            color: p.textPrimary,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.brandStrong,
          minimumSize: const Size(48, 36),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTokens.radiusSM),
          ),
          textStyle: textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w500,
            color: p.brandStrong,
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: p.textSecondary,
          backgroundColor: Colors.transparent,
          minimumSize: const Size(36, 36),
          iconSize: AppTokens.iconMD,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTokens.radiusSM),
          ),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        elevation: 0,
        focusElevation: 0,
        hoverElevation: 0,
        highlightElevation: 0,
        backgroundColor: p.brand,
        foregroundColor: p.onBrand,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusLG),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: p.surfaceSunken,
        selectedColor: p.brandSoft,
        disabledColor: p.surfaceSunken,
        side: BorderSide(color: p.border),
        labelStyle: textTheme.bodySmall?.copyWith(color: p.textSecondary),
        secondaryLabelStyle: textTheme.bodySmall?.copyWith(
          color: p.brandStrong,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusFull),
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? p.brand
              : Colors.transparent,
        ),
        checkColor: WidgetStatePropertyAll(p.onBrand),
        side: BorderSide(color: p.borderStrong, width: 1.3),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        visualDensity: VisualDensity.compact,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return p.onBrand;
          return p.surface;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return p.brand;
          return p.borderStrong;
        }),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: p.brand,
        inactiveTrackColor: p.border,
        thumbColor: p.brand,
        overlayColor: p.brand.withValues(alpha: 0.12),
        trackHeight: 3,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: p.brand,
        linearTrackColor: p.border,
        circularTrackColor: p.border,
        linearMinHeight: 3,
      ),
      dividerTheme: DividerThemeData(color: p.border, thickness: 1, space: 1),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStatePropertyAll(
          isDark ? p.borderStrong : AppTokens.slate300,
        ),
        thickness: const WidgetStatePropertyAll(6),
        radius: const Radius.circular(3),
        thumbVisibility: const WidgetStatePropertyAll(false),
        crossAxisMargin: 2,
        mainAxisMargin: 2,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: p.textSecondary,
        textColor: p.textPrimary,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        minLeadingWidth: 20,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusMD),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: isDark ? p.surfaceElevated : AppTokens.slate900,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: isDark ? p.textPrimary : AppTokens.white,
        ),
        actionTextColor: p.brand,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusMD),
        ),
        elevation: 12,
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(p.surfaceElevated),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppTokens.radiusMD),
              side: BorderSide(color: p.border),
            ),
          ),
          padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: p.brand,
        selectionColor: p.brand.withValues(alpha: 0.22),
        selectionHandleColor: p.brand,
      ),
      focusColor: p.brand.withValues(alpha: 0.12),
      hoverColor: p.hover,
      highlightColor: p.brand.withValues(alpha: 0.06),
    );
  }

  static OutlineInputBorder _border(Color color, {double width = 1}) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppTokens.radiusMD),
      borderSide: BorderSide(color: color, width: width),
    );
  }

  static TextTheme _textTheme(AppPalette p, ColorScheme scheme) {
    TextStyle base(
      double size,
      FontWeight weight, {
      double height = 1.55,
      double letterSpacing = 0,
    }) => TextStyle(
      fontSize: size,
      fontWeight: weight,
      height: height,
      letterSpacing: letterSpacing,
      color: p.textPrimary,
      fontFamily: AppTokens.fontFamily,
    );

    return TextTheme(
      displayLarge: base(40, FontWeight.w700, height: 1.2, letterSpacing: -0.8),
      displayMedium: base(
        34,
        FontWeight.w700,
        height: 1.22,
        letterSpacing: -0.6,
      ),
      displaySmall: base(
        28,
        FontWeight.w600,
        height: 1.25,
        letterSpacing: -0.4,
      ),
      headlineLarge: base(
        26,
        FontWeight.w600,
        height: 1.3,
        letterSpacing: -0.3,
      ),
      headlineMedium: base(
        22,
        FontWeight.w600,
        height: 1.35,
        letterSpacing: -0.2,
      ),
      headlineSmall: base(
        18,
        FontWeight.w600,
        height: 1.4,
        letterSpacing: -0.1,
      ),
      titleLarge: base(17, FontWeight.w600, height: 1.4),
      titleMedium: base(15, FontWeight.w600, height: 1.45),
      titleSmall: base(13.5, FontWeight.w600, height: 1.45),
      bodyLarge: base(15, FontWeight.w400, height: 1.7),
      bodyMedium: base(14, FontWeight.w400, height: 1.65),
      bodySmall: base(12.5, FontWeight.w400, height: 1.55),
      labelLarge: base(13.5, FontWeight.w600, height: 1.4),
      labelMedium: base(12, FontWeight.w500, height: 1.4),
      labelSmall: base(11, FontWeight.w500, height: 1.35, letterSpacing: 0.2),
    ).apply(bodyColor: p.textPrimary, displayColor: p.textPrimary);
  }
}
