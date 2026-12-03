// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

/// Self-drawn minimise / maximise / close buttons for the frameless Windows and
/// Linux windows.
///
/// macOS keeps its native traffic lights, so this widget is only mounted when
/// [PlatformInfo.chromeOverride] or the host platform says the chrome is ours.
///
/// The buttons use the platform caption metrics (46×caption-height hit areas,
/// flush to the top-right corner, red close hover) so the frameless window
/// still feels like a native one.
class WindowControls extends StatefulWidget {
  const WindowControls({super.key, required this.height});

  /// Height of the title bar; each button is as tall as the bar.
  final double height;

  @override
  State<WindowControls> createState() => _WindowControlsState();
}

class _WindowControlsState extends State<WindowControls> with WindowListener {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    windowManager.isMaximized().then(_sync);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  void _sync(bool value) {
    if (!mounted || _maximized == value) return;
    setState(() => _maximized = value);
  }

  Future<void> _minimize() async {
    if (await windowManager.isMinimized()) {
      await windowManager.restore();
    } else {
      await windowManager.minimize();
    }
  }

  Future<void> _toggleMaximize() async {
    if (await windowManager.isMaximized()) {
      await windowManager.unmaximize();
    } else {
      await windowManager.maximize();
    }
    // Some window managers do not emit a state event for programmatic
    // maximisation, so re-read the state instead of trusting the listener.
    _sync(await windowManager.isMaximized());
  }

  @override
  void onWindowMaximize() => _sync(true);

  @override
  void onWindowUnmaximize() => _sync(false);

  @override
  void onWindowRestore() => _sync(false);

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _slot(
          WindowCaptionButton.minimize(
            brightness: brightness,
            onPressed: _minimize,
          ),
        ),
        _slot(
          _maximized
              ? WindowCaptionButton.unmaximize(
                  brightness: brightness,
                  onPressed: _toggleMaximize,
                )
              : WindowCaptionButton.maximize(
                  brightness: brightness,
                  onPressed: _toggleMaximize,
                ),
        ),
        _slot(
          WindowCaptionButton.close(
            brightness: brightness,
            onPressed: () => windowManager.close(),
          ),
        ),
      ],
    );
  }

  Widget _slot(Widget child) =>
      SizedBox(width: 46, height: widget.height, child: child);
}
