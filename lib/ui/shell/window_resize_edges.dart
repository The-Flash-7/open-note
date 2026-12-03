// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/platform_info.dart';

/// Invisible resize borders for the frameless Windows and Linux windows.
///
/// Windows keeps its native resize border on the left, right and bottom edge
/// once the title bar is hidden, but the caption edge is gone, so only the
/// top, top-left and top-right corners have to be emulated there. Linux loses
/// every native border when the window is undecorated, so all eight edges are
/// emulated.
///
/// Dragging an edge starts the window manager's native resize loop, so speed
/// and feel match a system window.
class WindowResizeEdges extends StatefulWidget {
  const WindowResizeEdges({super.key, required this.child});

  final Widget child;

  @override
  State<WindowResizeEdges> createState() => _WindowResizeEdgesState();
}

class _WindowResizeEdgesState extends State<WindowResizeEdges>
    with WindowListener {
  bool _maximized = false;
  bool _frameless = false;

  static const _thickness = 6.0;
  static const _corner = 12.0;

  @override
  void initState() {
    super.initState();
    // Only Windows and Linux are frameless; everything else (macOS, iOS,
    // Android) keeps the native window and never touches window_manager, which
    // is not registered on mobile.
    final kind = PlatformInfo.chromeOverride ?? PlatformInfo.detect().kind;
    _frameless = kind == PlatformKind.windows || kind == PlatformKind.linux;
    if (!_frameless) return;
    windowManager.addListener(this);
    windowManager.isMaximized().then(_sync);
  }

  @override
  void dispose() {
    if (_frameless) windowManager.removeListener(this);
    super.dispose();
  }

  void _sync(bool value) {
    if (!mounted || _maximized == value) return;
    setState(() => _maximized = value);
  }

  @override
  void onWindowMaximize() => _sync(true);

  @override
  void onWindowUnmaximize() => _sync(false);

  @override
  void onWindowEnterFullScreen() => _sync(true);

  @override
  void onWindowLeaveFullScreen() => _sync(false);

  @override
  Widget build(BuildContext context) {
    if (!_frameless || _maximized) return widget.child;
    final all =
        (PlatformInfo.chromeOverride ?? PlatformInfo.detect().kind) ==
        PlatformKind.linux;
    return Stack(
      children: [
        Positioned.fill(child: widget.child),
        Positioned(
          left: _corner,
          right: _corner,
          top: 0,
          height: _thickness,
          child: _edge(ResizeEdge.top, SystemMouseCursors.resizeUp),
        ),
        Positioned(
          left: 0,
          top: _corner,
          bottom: _corner,
          width: _thickness,
          child: _edge(ResizeEdge.left, SystemMouseCursors.resizeLeft),
        ),
        Positioned(
          left: 0,
          top: 0,
          width: _corner,
          height: _corner,
          child: _edge(ResizeEdge.topLeft, SystemMouseCursors.resizeUpLeft),
        ),
        Positioned(
          right: 0,
          top: 0,
          width: _corner,
          height: _corner,
          child: _edge(ResizeEdge.topRight, SystemMouseCursors.resizeUpRight),
        ),
        if (all) ...[
          Positioned(
            right: 0,
            top: _corner,
            bottom: _corner,
            width: _thickness,
            child: _edge(ResizeEdge.right, SystemMouseCursors.resizeRight),
          ),
          Positioned(
            left: _corner,
            right: _corner,
            bottom: 0,
            height: _thickness,
            child: _edge(ResizeEdge.bottom, SystemMouseCursors.resizeDown),
          ),
          Positioned(
            left: 0,
            bottom: 0,
            width: _corner,
            height: _corner,
            child: _edge(
              ResizeEdge.bottomLeft,
              SystemMouseCursors.resizeDownLeft,
            ),
          ),
          Positioned(
            right: 0,
            bottom: 0,
            width: _corner,
            height: _corner,
            child: _edge(
              ResizeEdge.bottomRight,
              SystemMouseCursors.resizeDownRight,
            ),
          ),
        ],
      ],
    );
  }

  Widget _edge(ResizeEdge edge, MouseCursor cursor) {
    return MouseRegion(
      cursor: cursor,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => windowManager.startResizing(edge),
        child: const SizedBox.expand(),
      ),
    );
  }
}
