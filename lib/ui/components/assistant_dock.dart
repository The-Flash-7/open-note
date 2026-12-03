// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// A right-docked pane that grows and shrinks instead of appearing in a single
/// frame.
///
/// The child is laid out at its full width while the visible area expands, so
/// the panel reads as a drawer sliding out from the window edge. Re-laying the
/// child out on every frame squeezed its header and composer instead, which is
/// what made opening and closing the assistant feel abrupt.
///
/// Once fully closed the child leaves the tree: a hidden assistant should not
/// keep rebuilding or listening to the conversation.
class AssistantDock extends StatefulWidget {
  const AssistantDock({
    super.key,
    required this.open,
    required this.width,
    required this.child,
    this.reduceMotion = false,
    this.duration = AppTokens.motionPanel,
  });

  /// Whether the pane should take up space.
  final bool open;

  /// Full width of the pane, including the splitter.
  final double width;

  final Widget child;

  /// Skips the transition when the user turned on "reduce motion".
  final bool reduceMotion;

  final Duration duration;

  @override
  State<AssistantDock> createState() => _AssistantDockState();
}

class _AssistantDockState extends State<AssistantDock>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _reveal;

  Duration get _effectiveDuration =>
      widget.reduceMotion ? Duration.zero : widget.duration;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: _effectiveDuration,
      value: widget.open ? 1 : 0,
    );
    _reveal = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
  }

  @override
  void didUpdateWidget(AssistantDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.duration = _effectiveDuration;
    if (widget.reduceMotion && !oldWidget.reduceMotion) {
      _controller.value = widget.open ? 1 : 0;
    }
    if (widget.open == oldWidget.open) return;
    final target = widget.open ? 1.0 : 0.0;
    if (widget.reduceMotion) {
      _controller.value = target;
    } else {
      _controller.animateTo(target);
    }
  }

  @override
  void dispose() {
    _reveal.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _reveal,
      builder: (context, _) {
        final progress = _reveal.value.clamp(0.0, 1.0);
        if (progress <= 0) return const SizedBox.shrink();
        final full = widget.width;
        return SizedBox(
          width: full * progress,
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              minWidth: full,
              maxWidth: full,
              child: SizedBox(width: full, child: widget.child),
            ),
          ),
        );
      },
    );
  }
}
