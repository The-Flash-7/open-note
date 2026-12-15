// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import 'app/app.dart';
import 'app/app_services.dart';
import 'core/app_info.dart';
import 'core/logger.dart';
import 'core/platform_info.dart';
import 'core/window_size.dart';
import 'core/window_state.dart';
import 'services/desktop/panel_protocol.dart';
import 'services/desktop/quick_panel_manager.dart';
import 'services/desktop/single_instance.dart';
import 'services/desktop/tray_feature_controller.dart';
import 'services/desktop/tray_service.dart';
import 'ui/tray/inline_panels.dart';
import 'ui/tray/quick_capture_dialog.dart';
import 'ui/tray/tray_panel_app.dart';

Future<void> main(List<String> args) async {
  await runZonedGuarded<Future<void>>(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      await _initializeDiagnostics();

      FlutterError.onError = (details) {
        AppLogger.instance.error(
          'flutter',
          details.exceptionAsString(),
          error: details.exception,
          stackTrace: details.stack,
        );
        FlutterError.presentError(details);
      };
      ui.PlatformDispatcher.instance.onError = (error, stack) {
        AppLogger.instance.error(
          'uncaught',
          'Unhandled platform error',
          error: error,
          stackTrace: stack,
        );
        unawaited(AppLogger.instance.flush());
        return true;
      };

      await _bootstrap(args);
    },
    (error, stack) {
      AppLogger.instance.error(
        'uncaught',
        'Unhandled zone error',
        error: error,
        stackTrace: stack,
      );
      unawaited(AppLogger.instance.flush());
    },
  );
}

Future<void> _initializeDiagnostics() async {
  try {
    final support = await getApplicationSupportDirectory();
    final logDirectory = Directory(p.join(support.path, 'logs'));
    final file = await AppLogger.instance.attachFile(logDirectory);
    AppLogger.instance.info(
      'app',
      'OpenNote ${AppInfo.version}+${AppInfo.build} starting',
      data: {
        'os': Platform.operatingSystem,
        'osVersion': Platform.operatingSystemVersion,
        'dart': Platform.version,
        'locale': Platform.localeName,
        'debug': kDebugMode,
        'executable': Platform.resolvedExecutable,
        'supportDirectory': support.path,
        'logFile': file.path,
        'proxyConfigured': [
          for (final key in [
            'HTTP_PROXY',
            'HTTPS_PROXY',
            'ALL_PROXY',
            'NO_PROXY',
          ])
            if (Platform.environment[key]?.isNotEmpty ?? false) key,
        ],
      },
    );
  } catch (error, stack) {
    // The app must start even when the support directory is read-only.
    AppLogger.instance.warn(
      'bootstrap',
      'File logging could not be initialised',
      error: error,
      stackTrace: stack,
    );
  }
}

Future<void> _bootstrap(List<String> args) async {
  final platform = PlatformInfo.detect();
  // Login items launch with --hidden: OpenNote stays in the tray and never
  // brings a window to the front during login.
  final startHidden = platform.isDesktop && args.contains('--hidden');
  if (startHidden) {
    AppLogger.instance.info('app', 'Starting hidden (background launch)');
  }

  if (platform.isDesktop) {
    final panelArguments = await _secondaryPanelArguments();
    if (panelArguments != null) {
      final controller = await WindowController.fromCurrentEngine();
      await runTrayPanelApp(controller, panelArguments);
      await AppLogger.instance.flush();
      return;
    }
  }

  SingleInstanceGuard? instance;
  if (platform.isDesktop) {
    var guardFailed = false;
    try {
      instance = await SingleInstanceGuard.acquire();
    } catch (error, stack) {
      guardFailed = true;
      AppLogger.instance.warn(
        'bootstrap',
        'Single-instance guard failed; continuing without it',
        error: error,
        stackTrace: stack,
      );
    }
    if (!guardFailed && instance == null) {
      // Another instance received the activation message.
      await AppLogger.instance.flush();
      exit(0);
    }
  }

  AppServices services;
  try {
    services = await AppServices.bootstrap();
  } catch (error, stack) {
    AppLogger.instance.error(
      'bootstrap',
      'Failed to initialise OpenNote',
      error: error,
      stackTrace: stack,
    );
    runApp(_BootstrapErrorApp(error: error, stackTrace: stack));
    return;
  }

  if (platform.isDesktop) {
    await windowManager.ensureInitialized();
    // Design preview on a macOS host: render the Windows/Linux chrome. Set
    // before the first frame so the title bar builds with the right metrics.
    final previewChrome = kDebugMode
        ? Platform.environment['OPENNOTE_DEV_CHROME']
        : null;
    if (previewChrome != null) {
      PlatformInfo.chromeOverride = previewChrome == 'linux'
          ? PlatformKind.linux
          : PlatformKind.windows;
    }
    // Every desktop platform now draws its own title bar. macOS keeps the
    // native traffic lights inside the toolbar; Windows and Linux are
    // frameless and get the self-drawn caption buttons instead.
    //
    // Restore the remembered rectangle first. Only a real first run (or a
    // saved position that no longer intersects any monitor) falls back to the
    // 1100x720 default.
    final windowStore = WindowStateStore(services.database.rootDirectory);
    final savedWindow = await _restoreWindow(windowStore);
    final initialSize = savedWindow?.bounds.size ?? await _initialWindowSize();
    final options = WindowOptions(
      size: initialSize,
      // The three-pane desktop shell needs this much room for the note list,
      // the editor toolbar and the Cici panel to sit side by side.
      minimumSize: Size(
        math.min(960, initialSize.width),
        math.min(640, initialSize.height),
      ),
      center: savedWindow == null,
      title: 'OpenNote',
      titleBarStyle: TitleBarStyle.hidden,
      backgroundColor: Colors.transparent,
      // A hidden login launch must not create a taskbar/Dock entry. Closing
      // the main window later enters the same background mode.
      skipTaskbar: startHidden,
    );
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.setPreventClose(true);
      if (savedWindow != null) {
        try {
          await windowManager.setBounds(savedWindow.bounds);
        } catch (_) {
          // A display may have disappeared between the probe and this call.
          // Showing at the default centered position is still fine.
        }
      }
      if (startHidden) {
        // Stay in the tray. The remembered bounds are applied so the first
        // explicit open lands where the user left it.
        return;
      }
      await windowManager.show();
      if (savedWindow?.maximized == true) {
        await windowManager.maximize();
      }
      await windowManager.focus();
      if (previewChrome != null) {
        // The traffic lights sit where the preview window controls live.
        await windowManager.setTitleBarStyle(
          TitleBarStyle.hidden,
          windowButtonVisibility: false,
        );
      }
    });
    windowManager.addListener(_DesktopWindowListener(windowStore));
  }

  Future<void> showMain() async {
    if (!platform.isDesktop) return;
    // Leave background mode before showing: this restores the Dock tile on
    // macOS and the taskbar button on Windows/Linux. A login launch starts
    // transparent and click-through, so restore those too.
    if (Platform.isMacOS) {
      try {
        await windowManager.setOpacity(1);
      } catch (_) {}
      try {
        await windowManager.setIgnoreMouseEvents(false);
      } catch (_) {}
    }
    try {
      await windowManager.setSkipTaskbar(false);
    } catch (_) {}
    await windowManager.show();
    if (await windowManager.isMinimized()) {
      await windowManager.restore();
    }
    await windowManager.focus();
  }

  if (platform.isDesktop) {
    late final TrayService trayService;
    late final TrayFeatureController features;
    features = TrayFeatureController(
      services: services,
      onShowMain: showMain,
      onInlinePanel: (mode) async {
        await showMain();
        await Future<void>.delayed(const Duration(milliseconds: 180));
        final context = appNavigatorKey.currentContext;
        if (context == null || !context.mounted) return;
        final language = services.settings.settings.transcriptionLanguage;
        // The context was obtained after the await above.
        switch (mode) {
          case TrayPanelMode.quickCapture:
            // ignore: use_build_context_synchronously
            await showQuickCaptureDialog(
              context,
              onSave: (arguments) =>
                  features.handlePanelCall('quick.capture', arguments),
            );
          case TrayPanelMode.mediaImport:
            // ignore: use_build_context_synchronously
            await showMediaImportDialog(
              context,
              onCall: features.handlePanelCall,
              defaultLanguage: language,
            );
          case TrayPanelMode.recording:
            // ignore: use_build_context_synchronously
            await showRecordingDialog(
              context,
              onCall: features.handlePanelCall,
              defaultLanguage: language,
            );
          case TrayPanelMode.realtime:
            break;
        }
      },
      onRecordingChanged: (controller) {
        trayService.updateRecording(controller);
      },
      onSpeechChanged: (controller) {
        trayService.updateSpeech(controller);
      },
    );
    final panel = QuickPanelManager(onCall: features.handlePanelCall);
    features.bindPanel(panel);
    trayService = TrayService(
      services: services,
      features: features,
      onShowMain: showMain,
      onQuit: () async {
        try {
          await services.dispose().timeout(const Duration(seconds: 6));
        } catch (error) {
          // A long-running plugin must not keep the process alive after the
          // user explicitly chose Quit. The Python engine also watches our
          // parent pid, so it will exit even if disposal times out.
          AppLogger.instance.warn(
            'tray',
            'Service disposal timed out during quit',
            error: error,
          );
        }
        await trayService.dispose();
        await instance?.dispose();
        await AppLogger.instance.flush();
        exit(0);
      },
    );
    await features.init();
    await trayService.init();
    trayService.updateRecording(features.recording);
    trayService.updateSpeech(features.speech);

    if (instance != null) {
      instance.commands.listen((command) {
        if (command == 'show') showMain();
      });
    }

    Future<void> shutdown() async {
      await trayService.quit();
    }

    ProcessSignal.sigint.watch().listen((_) => unawaited(shutdown()));
    if (!Platform.isWindows) {
      ProcessSignal.sigterm.watch().listen((_) => unawaited(shutdown()));
    }
  } else {
    ProcessSignal.sigint.watch().listen((_) async {
      await services.dispose();
      await AppLogger.instance.flush();
      exit(0);
    });
  }

  runApp(OpenNoteApp(services: services));
}

/// Chooses a first-run window that fits the current display's work area.
/// The intended size is 1100x720 on every desktop platform.
Future<Size> _initialWindowSize() async {
  final fallback = preferredWindowSize();
  try {
    final display = await screenRetriever.getPrimaryDisplay();
    final extent = display.visibleSize ?? display.size;
    return initialWindowSizeFor(extent);
  } catch (_) {
    return fallback;
  }
}

/// Loads the remembered rectangle and keeps it on a display that still exists.
Future<SavedWindowState?> _restoreWindow(WindowStateStore store) async {
  final saved = await store.load();
  if (saved == null) return null;
  try {
    final areas = await _workAreas();
    final bounds = clampWindowBounds(saved.bounds, areas);
    if (bounds == null) return null;
    return SavedWindowState(bounds: bounds, maximized: saved.maximized);
  } catch (_) {
    return null;
  }
}

Future<List<Rect>> _workAreas() async {
  final displays = await screenRetriever.getAllDisplays();
  final areas = <Rect>[
    for (final display in displays)
      Rect.fromLTWH(
        display.visiblePosition?.dx ?? 0,
        display.visiblePosition?.dy ?? 0,
        display.visibleSize?.width ?? display.size.width,
        display.visibleSize?.height ?? display.size.height,
      ),
  ];
  if (areas.isNotEmpty) return areas;
  final primary = await screenRetriever.getPrimaryDisplay();
  return [
    Rect.fromLTWH(
      primary.visiblePosition?.dx ?? 0,
      primary.visiblePosition?.dy ?? 0,
      primary.visibleSize?.width ?? primary.size.width,
      primary.visibleSize?.height ?? primary.size.height,
    ),
  ];
}

/// Returns the decoded arguments when this engine is a tray panel. The main
/// window has no panel marker, so it continues through the normal boot path.
Future<Map<String, Object?>?> _secondaryPanelArguments() async {
  try {
    final controller = await WindowController.fromCurrentEngine();
    final raw = controller.arguments.trim();
    if (raw.isEmpty) return null;
    final decoded = jsonDecode(raw);
    if (decoded is Map && decoded['kind'] == 'opennote.tray-panel') {
      return decoded.map((key, value) => MapEntry(key.toString(), value));
    }
  } catch (_) {
    // Not running in a desktop_multi_window engine, or the plugin is absent.
  }
  return null;
}

class _DesktopWindowListener with WindowListener {
  _DesktopWindowListener(this.store);

  final WindowStateStore store;
  Timer? _saveDebounce;

  /// The last rectangle captured while the window was neither maximized nor
  /// full-screen. Maximizing then restoring must not overwrite it with the
  /// screen-sized bounds.
  Rect? _normalBounds;

  @override
  void onWindowClose() {
    // Closing the window is not quitting. Keep the process, the Python engine
    // and any recording/transcription alive in the background, and drop the
    // Dock/taskbar entry so background mode is visible only in the tray.
    _persistNow();
    unawaited(_enterBackground());
  }

  Future<void> _enterBackground() async {
    try {
      await windowManager.setSkipTaskbar(true);
    } catch (_) {}
    try {
      await windowManager.hide();
    } catch (_) {}
  }

  @override
  void onWindowResize() => _scheduleSave();

  @override
  void onWindowMove() => _scheduleSave();

  @override
  void onWindowMaximize() {
    _persistNow(maximized: true);
  }

  @override
  void onWindowUnmaximize() => _scheduleSave();

  void _scheduleSave() {
    _saveDebounce?.cancel();
    // Resizing emits many events per second; wait for the drag to settle.
    _saveDebounce = Timer(const Duration(milliseconds: 450), _persistNow);
  }

  Future<void> _persistNow({bool? maximized}) async {
    try {
      if (await windowManager.isFullScreen()) return;
      if (await windowManager.isMinimized()) return;
      final isMaximized = maximized ?? await windowManager.isMaximized();
      if (isMaximized) {
        final bounds = _normalBounds;
        if (bounds != null) {
          await store.save(bounds: bounds, maximized: true);
        }
        return;
      }
      final bounds = await windowManager.getBounds();
      if (bounds.width < 1 || bounds.height < 1) return;
      _normalBounds = bounds;
      await store.save(bounds: bounds, maximized: false);
    } catch (_) {
      // Geometry is cosmetic; a failure here must never block the app.
    }
  }
}

class _BootstrapErrorApp extends StatelessWidget {
  const _BootstrapErrorApp({required this.error, required this.stackTrace});
  final Object error;
  final StackTrace stackTrace;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    size: 40,
                    color: Color(0xFFEF4444),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'OpenNote 启动失败',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  SelectableText(
                    '$error',
                    style: const TextStyle(fontSize: 13),
                  ),
                  if (AppLogger.instance.logFilePath != null) ...[
                    const SizedBox(height: 8),
                    SelectableText(
                      '日志：${AppLogger.instance.logFilePath}',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Expanded(
                    child: SingleChildScrollView(
                      child: SelectableText(
                        '$stackTrace',
                        style: const TextStyle(
                          fontSize: 11,
                          fontFamily: 'JetBrainsMono',
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
