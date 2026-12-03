// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';

/// Draggable pane splitter, used between the note list and the editor and
/// between the editor and the Cici panel.
///
/// Only the hairline in the middle of the hit area is painted. Painting the
/// whole hit area meant a full-height coloured band appeared as soon as the
/// pointer crossed it, which read as the divider flashing; a one-pixel line
/// that thickens to brand on hover keeps the feedback calm.
///
/// The colours are fully opaque and interpolate between real surface colours,
/// for the same reason note cards do: fading towards a translucent tint can
/// show a one-frame colour jump while the pointer moves.
class SplitHandle extends StatefulWidget {
  const SplitHandle({
    super.key,
    required this.onDrag,
    this.invert = false,
    this.hitWidth = defaultHitWidth,
  });

  /// Width of the invisible drag target, also used by the layout when it has
  /// to budget space for the splitter.
  static const double defaultHitWidth = 7;

  /// Horizontal drag delta in logical pixels, positive towards the right.
  final ValueChanged<double> onDrag;

  /// Splitters that sit on the right edge of a pane report the opposite
  /// direction, because growing the pane means moving the handle left.
  final bool invert;

  /// Width of the invisible drag target.
  final double hitWidth;

  @override
  State<SplitHandle> createState() => _SplitHandleState();
}

class _SplitHandleState extends State<SplitHandle> {
  bool _hovered = false;

  void _setHovered(bool value) {
    if (_hovered == value) return;
    setState(() => _hovered = value);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => _setHovered(true),
      onExit: (_) => _setHovered(false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (details) => widget.onDrag(
          widget.invert ? -details.delta.dx : details.delta.dx,
        ),
        child: SizedBox(
          width: widget.hitWidth,
          child: Center(
            child: AnimatedContainer(
              duration: AppTokens.motionFast,
              curve: Curves.easeOut,
              width: _hovered ? 2 : 1,
              height: double.infinity,
              color: _hovered ? palette.brand : palette.border,
            ),
          ),
        ),
      ),
    );
  }
}
