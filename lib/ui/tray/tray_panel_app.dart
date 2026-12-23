// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import '../../domain/transcription_language.dart';
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';
import '../../services/desktop/panel_protocol.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/app_tokens.dart';
import 'tray_panel_client.dart';

const _bridge = WindowMethodChannel(
  'opennote.tray.bridge',
  mode: ChannelMode.unidirectional,
);

/// Hides the popover without tearing down the secondary engine. The caller
/// keeps running in the main engine, so hiding after an action must never
/// cancel the recording/transcription that was just started.
Future<void> _hidePanel() async {
  try {
    await windowManager.hide();
  } catch (_) {}
  try {
    await _bridge.invokeMethod('panel.visibility', {'visible': false});
  } catch (_) {
    // The main engine may already be shutting down.
  }
}

/// Entry point for the secondary tray window. The window has its own Flutter
/// engine, so it must not initialise AppServices or open the database.
Future<void> runTrayPanelApp(
  WindowController controller,
  Map<String, Object?> arguments,
) async {
  WidgetsFlutterBinding.ensureInitialized();
  final mode = trayPanelModeFromName(arguments['mode']?.toString());
  final locale = arguments['locale']?.toString() ?? 'zh';
  final theme = arguments['theme']?.toString() ?? 'system';
  final macos = arguments['macos'] == true || Platform.isMacOS;

  await windowManager.ensureInitialized();
  final showCaret = Platform.isMacOS;
  final options = WindowOptions(
    size: Size(
      trayPanelWindowWidth(mode),
      trayPanelWindowHeight(mode, showCaret: showCaret),
    ),
    center: false,
    title: 'OpenNote',
    titleBarStyle: TitleBarStyle.hidden,
    windowButtonVisibility: false,
    backgroundColor: Colors.transparent,
    // On macOS window_manager implements this by changing the whole app's
    // activation policy to accessory. That removes the Dock icon and makes the
    // main window lose focus while the panel engine is only prewarming. The
    // secondary panel shares the app's single Dock tile anyway.
    skipTaskbar: Platform.isMacOS ? null : true,
    alwaysOnTop: true,
  );
  await windowManager.waitUntilReadyToShow(options, () async {
    await windowManager.setPreventClose(true);
    if (!Platform.isMacOS) {
      // `titleBarStyle: hidden` still leaves the Windows/Linux non-client
      // frame in place, which is the thin dark outline and native shadow
      // visible around the floating card. Remove the frame entirely.
      await windowManager.setAsFrameless();
      await windowManager.setSkipTaskbar(true);
    }
    // On Windows, window_manager answers every WM_NCHITTEST with HTNOWHERE
    // while a window is marked non-resizable. That makes the whole panel
    // click-through, so text fields can never take focus. The native frame is
    // gone on Windows/Linux, and macOS keeps its own window controls hidden;
    // there is no resize border left to protect.
    if (!Platform.isWindows) {
      await windowManager.setResizable(false);
    }
    await windowManager.setAlwaysOnTop(true);
    // The card (and the macOS caret) are painted by Flutter. The native
    // window is only a transparent canvas, so it must not add its own shadow.
    await windowManager.setHasShadow(false);
    await windowManager.setBackgroundColor(Colors.transparent);
  });

  runApp(
    _TrayPanelApp(
      controller: controller,
      initialMode: mode,
      locale: locale,
      theme: theme,
      macos: macos,
      showCaret: showCaret,
    ),
  );
}

class _TrayPanelApp extends StatefulWidget {
  const _TrayPanelApp({
    required this.controller,
    required this.initialMode,
    required this.locale,
    required this.theme,
    required this.macos,
    required this.showCaret,
  });

  final WindowController controller;
  final TrayPanelMode initialMode;
  final String locale;
  final String theme;
  final bool macos;
  final bool showCaret;

  @override
  State<_TrayPanelApp> createState() => _TrayPanelAppState();
}

class _TrayPanelAppState extends State<_TrayPanelApp> with WindowListener {
  late final TrayPanelClient _client = TrayPanelClient();
  late TrayPanelMode _mode = widget.initialMode;
  late String _locale = widget.locale;
  late String _theme = widget.theme;
  Timer? _stateTimer;
  Timer? _activationRetry;
  int? _windowHandle;
  // The panel window is reused. Media import is a one-shot form, so every tray
  // open gets a fresh widget state (empty URL/title, no old error). Recording
  // and live transcription are intentionally not reset this way: their active
  // session must survive closing and reopening the popover.
  int _openSerial = 0;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _bindController();
    _client.init();
    unawaited(_resolveWindowHandle());
    _stateTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(_refreshState());
    });
  }

  Future<void> _resolveWindowHandle() async {
    try {
      _windowHandle = await windowManager.getId();
    } catch (_) {
      // The handle is only needed for the Windows activation workaround.
    }
  }

  /// Windows creates the panel on the same platform thread as the main window,
  /// so `window_manager.focus()` cannot change the thread's active window. Ask
  /// the main engine to activate it from the runner's platform thread instead.
  ///
  /// The shell restores focus to the main window right after the tray menu
  /// closes, which can land after the first activation. Keep re-asserting the
  /// panel for a short window instead of relying on a single call.
  void _activateWindowsPanel({bool retry = false}) {
    if (!Platform.isWindows) return;
    unawaited(_activateWindowsPanelOnce());
    if (!retry) return;
    _activationRetry?.cancel();
    var attempts = 0;
    // The first open races window creation, so the native handle may not be
    // known yet. Keep retrying for ~1.5s; the shell can also restore the main
    // window after the tray menu closes, so one successful activation is not
    // enough.
    _activationRetry = Timer.periodic(const Duration(milliseconds: 150), (
      timer,
    ) async {
      attempts++;
      if (!mounted || attempts > 10) {
        timer.cancel();
        return;
      }
      await _activateWindowsPanelOnce();
    });
  }

  Future<void> _activateWindowsPanelOnce() async {
    var handle = _windowHandle;
    if (handle == null) {
      await _resolveWindowHandle();
      handle = _windowHandle;
    }
    if (handle == null || !mounted) return;
    try {
      await _bridge.invokeMethod('panel.activate', {'handle': handle});
    } catch (_) {
      // The main engine may already be shutting down.
    }
  }

  Future<void> _bindController() async {
    await widget.controller.setWindowMethodHandler((call) async {
      if (call.method == 'open') {
        final raw = call.arguments;
        if (raw is Map) {
          final mode = trayPanelModeFromName(raw['mode']?.toString());
          final locale = raw['locale']?.toString();
          final theme = raw['theme']?.toString();
          if ((locale != null && locale != _locale) ||
              (theme != null && theme != _theme)) {
            setState(() {
              if (locale != null) _locale = locale;
              if (theme != null) _theme = theme;
            });
          }
          await _switchMode(mode, position: _readPosition(raw['position']));
        }
        return {'ok': true};
      }
      if (call.method == 'close') {
        await _hidePanel();
        return {'ok': true};
      }
      if (call.method == 'position') {
        final position = _readPosition(call.arguments);
        if (position != null) {
          final size = Size(
            trayPanelWindowWidth(_mode),
            trayPanelWindowHeight(_mode, showCaret: widget.showCaret),
          );
          await windowManager.setPosition(
            await _clampToDisplay(position, size, showCaret: widget.showCaret),
          );
        }
        return {'ok': true};
      }
      if (call.method == 'event') {
        final raw = call.arguments;
        if (raw is Map) {
          _client.applyEvent(raw['type']?.toString(), raw['data']);
        }
        return {'ok': true};
      }
      return null;
    });
  }

  Offset? _readPosition(Object? raw) {
    if (raw is! Map) return null;
    final x = (raw['x'] as num?)?.toDouble();
    final y = (raw['y'] as num?)?.toDouble();
    if (x == null || y == null) return null;
    return Offset(x, y);
  }

  Future<void> _refreshState() async {
    if (!mounted) return;
    try {
      if (!await windowManager.isVisible()) return;
    } catch (_) {
      return;
    }
    await _client.call('snapshot');
  }

  Future<void> _switchMode(TrayPanelMode mode, {Offset? position}) async {
    if (!mounted) return;
    setState(() {
      _mode = mode;
      _openSerial++;
    });
    final size = Size(
      trayPanelWindowWidth(mode),
      trayPanelWindowHeight(mode, showCaret: widget.showCaret),
    );
    await windowManager.setSize(size);
    if (position != null) {
      await windowManager.setPosition(
        await _clampToDisplay(position, size, showCaret: widget.showCaret),
      );
    } else {
      await windowManager.center();
    }
    await windowManager.show();
    try {
      await windowManager.focus();
    } catch (_) {}
    _activateWindowsPanel(retry: true);
    // Do not call focus() again after this point. A delayed
    // SetForegroundWindow can arrive after the user has clicked a text field
    // and steal focus back from it.
  }

  /// Keeps the caret under the status item even when that item is close to a
  /// screen edge. The native window is only a couple of pixels wider than the
  /// card so the border is not clipped at the edge.
  Future<Offset> _clampToDisplay(
    Offset position,
    Size size, {
    required bool showCaret,
  }) async {
    try {
      final displays = await screenRetriever.getAllDisplays();
      if (displays.isEmpty) return position;
      final display = displays.firstWhere((display) {
        final origin = display.visiblePosition ?? Offset.zero;
        final extent = display.visibleSize ?? display.size;
        final frame = Rect.fromLTWH(
          origin.dx,
          origin.dy,
          extent.width,
          extent.height,
        );
        return frame.contains(
          position +
              Offset(size.width / 2, showCaret ? trayPanelCaretHeight : 1),
        );
      }, orElse: () => displays.first);
      final origin = display.visiblePosition ?? Offset.zero;
      final extent = display.visibleSize ?? display.size;
      final frame = Rect.fromLTWH(
        origin.dx,
        origin.dy,
        extent.width,
        extent.height,
      );
      final minX = frame.left + 8;
      final maxX = frame.right - size.width - 8;
      final minY = frame.top + (showCaret ? 4 : 8);
      final maxY = frame.bottom - size.height - 8;
      final x = maxX >= minX
          ? position.dx.clamp(minX, maxX).toDouble()
          : frame.left;
      final y = maxY >= minY ? position.dy.clamp(minY, maxY).toDouble() : minY;
      return Offset(x, y);
    } catch (_) {
      return position;
    }
  }

  Future<void> _close() async {
    await _hidePanel();
  }

  @override
  void onWindowClose() {
    // The panel is reusable. Closing it only hides the window; the main engine
    // keeps recording/transcribing in the background.
    unawaited(_hidePanel());
  }

  @override
  void dispose() {
    _stateTimer?.cancel();
    _activationRetry?.cancel();
    windowManager.removeListener(this);
    _client.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = switch (_theme) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      locale: Locale(_locale == 'en' ? 'en' : 'zh'),
      supportedLocales: const [Locale('zh'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
        child: Focus(
          // The panel's text fields own focus. A competing autofocus on the
          // root was able to reclaim it after the native window activated,
          // which made the caret blink once and disappear.
          autofocus: false,
          child: Listener(
            behavior: HitTestBehavior.translucent,
            // A click on the panel must also make it the active Win32 window;
            // otherwise the tap reaches Flutter but the keyboard stays with
            // the main window.
            onPointerDown: Platform.isWindows
                ? (_) => _activateWindowsPanel()
                : null,
            child: _PanelFrame(
              mode: _mode,
              client: _client,
              macos: widget.macos,
              showCaret: widget.showCaret,
              mediaSession: _openSerial,
              onClose: _close,
            ),
          ),
        ),
      ),
    );
  }
}

class _PanelFrame extends StatelessWidget {
  const _PanelFrame({
    required this.mode,
    required this.client,
    required this.macos,
    required this.showCaret,
    required this.mediaSession,
    required this.onClose,
  });

  final TrayPanelMode mode;
  final TrayPanelClient client;
  final bool macos;
  final bool showCaret;
  final int mediaSession;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final cardColor = palette.surfaceElevated;
    final radius = BorderRadius.circular(18);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          Positioned.fill(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                trayPanelSideApron,
                showCaret ? trayPanelCaretHeight : 0,
                trayPanelSideApron,
                trayPanelBottomApron,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: cardColor,
                  borderRadius: radius,
                  border: Border.all(color: palette.border),
                ),
                child: ClipRRect(
                  borderRadius: radius,
                  child: Column(
                    children: [
                      _Header(mode: mode, onClose: onClose),
                      Expanded(
                        child: ValueListenableBuilder<Map<String, Object?>>(
                          valueListenable: client.state,
                          builder: (context, state, _) {
                            return AnimatedSwitcher(
                              duration: const Duration(milliseconds: 180),
                              child: KeyedSubtree(
                                key: ValueKey(mode),
                                child: switch (mode) {
                                  TrayPanelMode.quickCapture =>
                                    _QuickCapturePanel(client: client),
                                  TrayPanelMode.mediaImport => _MediaPanel(
                                    key: ValueKey('media-import-$mediaSession'),
                                    client: client,
                                    state: state,
                                  ),
                                  TrayPanelMode.recording => _RecordingPanel(
                                    client: client,
                                    state: state,
                                  ),
                                  TrayPanelMode.realtime => _RealtimePanel(
                                    client: client,
                                    state: state,
                                    macos: macos,
                                  ),
                                },
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (showCaret)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Center(
                child: _PopoverCaret(
                  color: cardColor,
                  borderColor: palette.border,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PopoverCaret extends StatelessWidget {
  const _PopoverCaret({required this.color, required this.borderColor});

  final Color color;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 24,
      height: trayPanelCaretHeight + 2,
      child: CustomPaint(
        painter: _PopoverCaretPainter(color: color, borderColor: borderColor),
      ),
    );
  }
}

class _PopoverCaretPainter extends CustomPainter {
  const _PopoverCaretPainter({required this.color, required this.borderColor});

  final Color color;
  final Color borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    // Extend the fill two pixels into the card. The card's top border is
    // painted underneath this overlap, so the caret reads as one continuous
    // surface instead of a triangle sitting on a closed horizontal line.
    final fill = Path()
      ..moveTo(0, size.height)
      ..lineTo(size.width / 2, 0)
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(fill, Paint()..color = color);

    // Keep the outline on the fill's own edges, then clip away the two pixels
    // that overlap the card. Drawing it from the shorter caret height instead
    // leaves a thin, offset wedge inside the white triangle at both sides.
    final border = Path()
      ..moveTo(0, size.height)
      ..lineTo(size.width / 2, 0)
      ..lineTo(size.width, size.height);
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width, trayPanelCaretHeight));
    canvas.drawPath(
      border,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _PopoverCaretPainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.borderColor != borderColor;
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.mode, required this.onClose});

  final TrayPanelMode mode;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SizedBox(
      height: 46,
      child: Row(
        children: [
          Expanded(
            child: DragToMoveArea(
              child: Padding(
                padding: const EdgeInsets.only(left: 14),
                child: Row(
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: palette.brandSoft,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        _iconFor(mode),
                        size: 15,
                        color: palette.brandStrong,
                      ),
                    ),
                    const SizedBox(width: 9),
                    Text(
                      trayPanelModeTitle(mode),
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: palette.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: context.tr('关闭'),
            onPressed: onClose,
            icon: Icon(
              Icons.close_rounded,
              size: 18,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }

  IconData _iconFor(TrayPanelMode mode) => switch (mode) {
    TrayPanelMode.quickCapture => Icons.bolt_rounded,
    TrayPanelMode.mediaImport => Icons.movie_creation_outlined,
    TrayPanelMode.recording => Icons.mic_none_rounded,
    TrayPanelMode.realtime => Icons.graphic_eq_rounded,
  };
}

// ---------------------------------------------------------------------------
// Quick capture
// ---------------------------------------------------------------------------

class _QuickCapturePanel extends StatefulWidget {
  const _QuickCapturePanel({required this.client});

  final TrayPanelClient client;

  @override
  State<_QuickCapturePanel> createState() => _QuickCapturePanelState();
}

class _QuickCapturePanelState extends State<_QuickCapturePanel> {
  final TextEditingController _content = TextEditingController();
  final TextEditingController _title = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _content.dispose();
    _title.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_content.text.trim().isEmpty) {
      setState(() => _error = '写点什么再保存吧');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final result = await widget.client.call('quick.capture', {
      'title': _title.text.trim(),
      'content': _content.text.trim(),
    });
    if (!mounted) return;
    if (result['ok'] == true) {
      _content.clear();
      _title.clear();
      setState(() => _saving = false);
      // The note is already committed; close the popover so the user can carry
      // on with whatever they were doing.
      await _hidePanel();
    } else {
      setState(() {
        _saving = false;
        _error = result['error']?.toString() ?? '保存失败';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter, meta: true): _save,
          const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '先记下来，稍后再整理。',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: palette.textTertiary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _title,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                hintText: context.tr('标题（可选）'),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: TextField(
                controller: _content,
                autofocus: true,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                decoration: InputDecoration(
                  hintText: context.tr('灵感、片段、待办、突然想到的一句话…'),
                  alignLabelWithHint: true,
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: palette.danger, fontSize: 12),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  '⌘/Ctrl + Enter 保存',
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
                ),
                const Spacer(),
                TextButton(onPressed: _hidePanel, child: const Text('取消')),
                const SizedBox(width: 6),
                FilledButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: _saving
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check_rounded, size: 16),
                  label: const Text('保存'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _LanguagePicker extends StatelessWidget {
  const _LanguagePicker({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final normalized = normalizeTranscriptionLanguage(value);
    return DropdownButtonFormField<String>(
      key: ValueKey(normalized),
      initialValue: normalized,
      isExpanded: true,
      menuMaxHeight: 280,
      decoration: InputDecoration(
        labelText: context.tr('识别语言'),
        isDense: true,
        prefixIcon: const Icon(Icons.translate_rounded, size: 18),
      ),
      items: [
        for (final language in transcriptionLanguages)
          DropdownMenuItem(value: language.code, child: Text(language.label)),
      ],
      onChanged: (value) {
        if (value != null) onChanged(value);
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Media import
// ---------------------------------------------------------------------------

class _MediaPanel extends StatefulWidget {
  const _MediaPanel({super.key, required this.client, required this.state});

  final TrayPanelClient client;
  final Map<String, Object?> state;

  @override
  State<_MediaPanel> createState() => _MediaPanelState();
}

class _MediaPanelState extends State<_MediaPanel> {
  final TextEditingController _url = TextEditingController();
  final TextEditingController _title = TextEditingController();
  String? _path;
  bool _starting = false;
  String? _error;
  String? _language;

  String get _defaultLanguage => normalizeTranscriptionLanguage(
    widget.state['transcriptionLanguage']?.toString(),
  );

  @override
  void dispose() {
    _url.dispose();
    _title.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: [
        'mp4',
        'mov',
        'mkv',
        'webm',
        'avi',
        'mp3',
        'm4a',
        'wav',
        'aac',
        'flac',
        'ogg',
      ],
    );
    final path = picked?.path;
    if (path == null) return;
    setState(() {
      _path = path;
      _url.clear();
      _error = null;
    });
  }

  Future<void> _start() async {
    if (_starting) return;
    if (_path == null && _url.text.trim().isEmpty) {
      setState(() => _error = '选择文件或粘贴链接');
      return;
    }
    setState(() {
      _starting = true;
      _error = null;
    });
    final result = await widget.client.call('media.start', {
      'path': _path ?? '',
      'url': _path == null ? _url.text.trim() : '',
      'title': _title.text.trim(),
      'language': _language ?? _defaultLanguage,
    });
    if (!mounted) return;
    setState(() {
      _starting = false;
      _error = result['ok'] == true
          ? null
          : result['error']?.toString() ?? '无法开始转换';
    });
    if (result['ok'] == true) {
      // Conversion runs in the main engine. Close the popover immediately and
      // let the completion notification bring the result back into view.
      await _hidePanel();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final media = widget.state['media'];
    final task = media is Map ? media : null;
    final running =
        task != null &&
        (task['status'] == 'running' || task['status'] == 'queued');
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _url,
            enabled: _path == null,
            decoration: InputDecoration(
              labelText: context.tr('视频/音频链接'),
              hintText: context.tr('粘贴链接，支持 yt-dlp 可解析的站点'),
              prefixIcon: const Icon(Icons.link_rounded, size: 18),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: _pickFile,
                icon: const Icon(Icons.folder_open_rounded, size: 16),
                label: const Text('选择文件'),
              ),
              const SizedBox(width: 10),
              if (_path != null)
                Expanded(
                  child: Text(
                    _path!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                )
              else
                Text(
                  '支持常见音视频格式',
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
                ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _title,
            decoration: InputDecoration(
              labelText: context.tr('笔记标题（可选）'),
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          _LanguagePicker(
            value: _language ?? _defaultLanguage,
            onChanged: (value) => setState(() => _language = value),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(color: palette.danger, fontSize: 12),
            ),
          ],
          if (task != null) ...[
            const SizedBox(height: 14),
            _TaskCard(task: task, onCancel: running ? _cancel : null),
          ],
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: running || _starting ? null : _start,
            icon: _starting
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.play_arrow_rounded, size: 18),
            label: Text(running ? '正在后台转换…' : '开始转换'),
          ),
          const SizedBox(height: 8),
          Text(
            '转换在后台进行，完成后会发送系统通知。',
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
          ),
        ],
      ),
    );
  }

  Future<void> _cancel() async {
    await widget.client.call('media.cancel');
  }
}

class _TaskCard extends StatelessWidget {
  const _TaskCard({required this.task, this.onCancel});

  final Map task;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final status = task['status']?.toString() ?? 'running';
    final done = status == 'done';
    final error = status == 'error';
    final progress = (task['fraction'] as num?)?.toDouble();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusMD),
        border: Border.all(
          color: error ? palette.danger.withValues(alpha: 0.4) : palette.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                done
                    ? Icons.check_circle_rounded
                    : error
                    ? Icons.error_outline_rounded
                    : Icons.autorenew_rounded,
                size: 16,
                color: done
                    ? palette.brandStrong
                    : error
                    ? palette.danger
                    : palette.textSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  task['title']?.toString() ?? '音视频笔记',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (onCancel != null)
                TextButton(onPressed: onCancel, child: const Text('取消')),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            task['message']?.toString() ?? '',
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: palette.textSecondary),
          ),
          if (!done && !error && progress != null) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: progress.clamp(0, 1).toDouble(),
                minHeight: 4,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Recording
// ---------------------------------------------------------------------------

class _RecordingPanel extends StatefulWidget {
  const _RecordingPanel({required this.client, required this.state});

  final TrayPanelClient client;
  final Map<String, Object?> state;

  @override
  State<_RecordingPanel> createState() => _RecordingPanelState();
}

class _RecordingPanelState extends State<_RecordingPanel> {
  late String _language;
  bool _languageTouched = false;

  @override
  void initState() {
    super.initState();
    _language = normalizeTranscriptionLanguage(
      widget.state['transcriptionLanguage']?.toString(),
    );
  }

  @override
  void didUpdateWidget(covariant _RecordingPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_languageTouched) return;
    _language = normalizeTranscriptionLanguage(
      widget.state['transcriptionLanguage']?.toString(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final client = widget.client;
    final state = widget.state;
    final palette = context.palette;
    final raw = state['recording'];
    final recording = raw is Map ? raw : const {};
    final phase = recording['phase']?.toString() ?? 'idle';
    final active = phase == 'recording' || phase == 'paused';
    final paused = phase == 'paused';
    final processing = phase == 'processing' || phase == 'stopping';
    final error = recording['error']?.toString();
    final hasError = error != null && error.trim().isNotEmpty;
    final elapsed = Duration(
      milliseconds: (recording['elapsedMs'] as num?)?.toInt() ?? 0,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!hasError) ...[
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 220),
                              width: 84,
                              height: 84,
                              decoration: BoxDecoration(
                                color: active
                                    ? (paused
                                          ? palette.surfaceSunken
                                          : palette.brandSoft)
                                    : palette.surface,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: active && !paused
                                      ? palette.danger.withValues(alpha: 0.45)
                                      : palette.border,
                                ),
                              ),
                              child: Icon(
                                active
                                    ? (paused
                                          ? Icons.pause_rounded
                                          : Icons.mic_rounded)
                                    : Icons.mic_none_rounded,
                                size: 36,
                                color: active && !paused
                                    ? palette.danger
                                    : palette.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              _formatDuration(elapsed),
                              style: Theme.of(context).textTheme.displaySmall
                                  ?.copyWith(
                                    fontWeight: FontWeight.w300,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                    color: palette.textPrimary,
                                  ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              recording['status']?.toString() ?? '未录音',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: active && !paused
                                        ? palette.danger
                                        : palette.textTertiary,
                                  ),
                            ),
                          ] else ...[
                            Icon(
                              Icons.error_outline_rounded,
                              size: 40,
                              color: palette.danger,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              '录音失败',
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(
                                    color: palette.danger,
                                    fontWeight: FontWeight.w600,
                                  ),
                            ),
                          ],
                          if (hasError) ...[
                            const SizedBox(height: 10),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: palette.danger.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                error,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: palette.danger,
                                  fontSize: 12,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (processing) ...[
            const LinearProgressIndicator(minHeight: 3),
            const SizedBox(height: 12),
            Text(
              '录音已保存，正在调用本地 whisper 转写并生成笔记…',
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
            ),
          ] else ...[
            if (!active) ...[
              _LanguagePicker(
                value: _language,
                onChanged: (value) => setState(() {
                  _language = value;
                  _languageTouched = true;
                }),
              ),
              const SizedBox(height: 10),
            ],
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: active
                        ? () => client.call(
                            paused ? 'recording.resume' : 'recording.pause',
                          )
                        : null,
                    icon: Icon(
                      paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                      size: 18,
                    ),
                    label: Text(paused ? '继续' : '暂停'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () async {
                      if (active) {
                        final result = await client.call('recording.stop');
                        if (result['ok'] != false) await _hidePanel();
                      } else {
                        await client.call('recording.start', {
                          'language': _language,
                        });
                      }
                    },
                    icon: Icon(
                      active ? Icons.stop_rounded : Icons.mic_rounded,
                      size: 18,
                    ),
                    label: Text(active ? '停止并转写' : '开始录音'),
                  ),
                ),
              ],
            ),
            if (!active) ...[
              const SizedBox(height: 10),
              Text(
                '停止后会自动转写为笔记；退出面板不会中断录音。',
                textAlign: TextAlign.center,
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
              ),
            ],
          ],
        ],
      ),
    );
  }

  String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes.toString().padLeft(2, '0');
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    final hours = duration.inHours;
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }
}

// ---------------------------------------------------------------------------
// macOS live Speech
// ---------------------------------------------------------------------------

class _RealtimePanel extends StatefulWidget {
  const _RealtimePanel({
    required this.client,
    required this.state,
    required this.macos,
  });

  final TrayPanelClient client;
  final Map<String, Object?> state;
  final bool macos;

  @override
  State<_RealtimePanel> createState() => _RealtimePanelState();
}

class _RealtimePanelState extends State<_RealtimePanel> {
  final ScrollController _scroll = ScrollController();
  bool _followTail = true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  /// Keep following new speech while the user is at the bottom, but let them
  /// scroll back through earlier text without being yanked down again.
  void _onScroll() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    _followTail = position.pixels >= position.maxScrollExtent - 24;
  }

  @override
  void didUpdateWidget(covariant _RealtimePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldText = _speechText(oldWidget.state);
    final newText = _speechText(widget.state);
    if (oldText != newText && _followTail) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });
    }
  }

  String _speechText(Map<String, Object?> state) {
    final raw = state['speech'];
    return raw is Map ? raw['text']?.toString() ?? '' : '';
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final raw = widget.state['speech'];
    final speech = raw is Map ? raw : const {};
    final phase = speech['phase']?.toString() ?? 'idle';
    final active = phase == 'listening' || phase == 'starting';
    final processing = phase == 'processing' || phase == 'stopping';
    final text = speech['text']?.toString() ?? '';
    final error = speech['error']?.toString();
    final onDevice = speech['onDevice'] == true;
    final elapsed = Duration(
      milliseconds: (speech['elapsedMs'] as num?)?.toInt() ?? 0,
    );

    if (!widget.macos) {
      return const Center(child: Text('实时转录仅支持 macOS'));
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: active ? palette.danger : palette.borderStrong,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                speech['status']?.toString() ?? '未开始',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: active ? palette.danger : palette.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Text(
                _formatDuration(elapsed),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: palette.textTertiary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            onDevice ? '本机离线识别 · macOS Speech' : 'macOS Speech · 系统识别',
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
          ),
          const SizedBox(height: 10),
          // Three lines of live text are enough for a glance. The transcript
          // keeps scrolling inside this box instead of stretching the whole
          // popover to half the screen.
          SizedBox(
            height: 104,
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(AppTokens.radiusMD),
                border: Border.all(color: palette.border),
              ),
              child: Stack(
                children: [
                  if (text.isEmpty)
                    Center(
                      child: Text(
                        active ? '正在听…' : '点击开始，把麦克风里的声音实时转成文字。',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: palette.textTertiary,
                        ),
                      ),
                    )
                  else
                    Scrollbar(
                      controller: _scroll,
                      thumbVisibility: false,
                      child: SingleChildScrollView(
                        controller: _scroll,
                        physics: const ClampingScrollPhysics(),
                        child: SelectableText(
                          text,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                height: 1.65,
                                color: palette.textPrimary,
                              ),
                        ),
                      ),
                    ),
                  if (text.isNotEmpty)
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      child: IgnorePointer(
                        child: Container(
                          height: 22,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                palette.surface,
                                palette.surface.withValues(alpha: 0),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (error != null) ...[
            const SizedBox(height: 8),
            Text(error, style: TextStyle(color: palette.danger, fontSize: 12)),
          ],
          const SizedBox(height: 12),
          if (processing)
            const Center(child: LinearProgressIndicator(minHeight: 3))
          else
            Row(
              children: [
                Expanded(
                  child: Text(
                    '临时结果只写入临时文件，停止时再统一整理成笔记。',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: palette.textTertiary,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.icon(
                  onPressed: () async {
                    if (active) {
                      // Stop first so the bridge call is already on its way,
                      // then close. Note creation continues in the main
                      // engine and reports through a system notification.
                      final stopping = widget.client.call('speech.stop');
                      await _hidePanel();
                      unawaited(stopping);
                    } else {
                      await widget.client.call('speech.start');
                    }
                  },
                  icon: Icon(
                    active ? Icons.stop_rounded : Icons.mic_rounded,
                    size: 18,
                  ),
                  label: Text(active ? '停止并生成笔记' : '开始实时转录'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes.toString().padLeft(2, '0');
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }
}
