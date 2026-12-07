// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'package:flutter/gestures.dart';

import 'app_scope.dart';
import 'app_services.dart';
import 'app_state.dart';
import '../ui/onboarding/onboarding_flow.dart';
import '../ui/shell/app_shell.dart';
import '../ui/shell/window_resize_edges.dart';
import '../ui/theme/app_theme.dart';

/// Root navigator, used by the Windows quick-capture dialog and the tray
/// feature controller.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

class OpenNoteApp extends StatefulWidget {
  const OpenNoteApp({super.key, required this.services, this.appState});

  final AppServices services;
  final AppState? appState;

  @override
  State<OpenNoteApp> createState() => _OpenNoteAppState();
}

class _OpenNoteAppState extends State<OpenNoteApp> {
  late final AppState _state = widget.appState ?? AppState(widget.services);

  @override
  void dispose() {
    if (widget.appState == null) _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.services.settings,
      builder: (context, _) {
        final settings = widget.services.settings.settings;
        final themeMode = switch (settings.themeMode) {
          'light' => ThemeMode.light,
          'dark' => ThemeMode.dark,
          _ => ThemeMode.system,
        };
        final locale = settings.locale == 'en'
            ? const Locale('en')
            : const Locale('zh');
        Intl.defaultLocale = locale.languageCode;
        return AppScope(
          services: widget.services,
          state: _state,
          child: MaterialApp(
            navigatorKey: appNavigatorKey,
            title: 'OpenNote',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(),
            darkTheme: AppTheme.dark(),
            themeMode: themeMode,
            themeAnimationDuration: const Duration(milliseconds: 220),
            locale: locale,
            supportedLocales: const [Locale('zh'), Locale('en')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            scrollBehavior: const _AppScrollBehavior(),
            builder: (context, child) {
              final media = MediaQuery.of(context);
              final scale = media.textScaler.scale(1.0) * settings.fontScale;
              return MediaQuery(
                data: media.copyWith(textScaler: TextScaler.linear(scale)),
                // Frameless windows need their resize borders back; the
                // widget is a no-op on macOS, iOS and Android.
                child: WindowResizeEdges(
                  child: child ?? const SizedBox.shrink(),
                ),
              );
            },
            home: settings.onboardingComplete
                ? const AppShell()
                : const OnboardingFlow(),
          ),
        );
      },
    );
  }
}

class _AppScrollBehavior extends MaterialScrollBehavior {
  const _AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  };
}
