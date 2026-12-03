// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'app/app.dart';
import 'app/app_services.dart';
import 'core/logger.dart';
import 'core/platform_info.dart';
import 'services/desktop/quick_panel_manager.dart';
import 'services/desktop/single_instance.dart';
import 'services/desktop/tray_feature_controller.dart';
import 'services/desktop/tray_service.dart';
import 'ui/tray/tray_panel_app.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final platform = PlatformInfo.detect();

  if (platform.isDesktop) {
    final panelArguments = await _secondaryPanelArguments();
    if (panelArguments != null) {
      final controller = await WindowController.fromCurrentEngine();
      await runTrayPanelApp(controller, panelArguments);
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
    final options = WindowOptions(
      size: const Size(1360, 900),
      // The three-pane desktop shell needs this much room for the note list,
      // the editor toolbar and the Cici panel to sit side by side.
      minimumSize: const Size(1100, 700),
      center: true,
      title: 'OpenNote',
      titleBarStyle: TitleBarStyle.hidden,
      backgroundColor: Colors.transparent,
      skipTaskbar: false,
    );
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.setPreventClose(true);
      await windowManager.show();
      await windowManager.focus();
      if (previewChrome != null) {
        // The traffic lights sit where the preview window controls live.
        await windowManager.setTitleBarStyle(
          TitleBarStyle.hidden,
          windowButtonVisibility: false,
        );
      }
    });
    windowManager.addListener(_DesktopWindowListener());
  }

  Future<void> showMain() async {
    if (!platform.isDesktop) return;
    await windowManager.show();
    if (await windowManager.isMinimized()) {
      await windowManager.restore();
    }
    await windowManager.focus();
  }

  if (platform.isDesktop) {
    late final TrayService trayService;
    final features = TrayFeatureController(
      services: services,
      onShowMain: showMain,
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
      exit(0);
    });
  }

  runApp(OpenNoteApp(services: services));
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
  @override
  void onWindowClose() {
    // Closing the window is not quitting. Keep the process, the Python engine
    // and any recording/transcription alive in the background.
    windowManager.hide();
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
