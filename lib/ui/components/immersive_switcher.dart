// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// Slides the immersive Cici workspace over the normal shell instead of
/// swapping the whole body in one frame.
///
/// The workspace stays mounted underneath, so leaving immersive mode returns to
/// the exact note, scroll offset and selection you left, and there is never a
/// moment where both layouts are half-transparent and their text bleeds into
/// each other. The panel enters from the right edge, echoing the docked Cici
/// pane it grew out of.
class ImmersiveSwitcher extends StatefulWidget {
  const ImmersiveSwitcher({
    super.key,
    required this.immersive,
    required this.workspace,
    required this.immersiveChild,
    this.duration = AppTokens.motionImmersive,
    this.reduceMotion = false,
  });

  final bool immersive;
  final Widget workspace;
  final Widget immersiveChild;
  final Duration duration;

  /// Skips the slide when the user turned on "reduce motion".
  final bool reduceMotion;

  @override
  State<ImmersiveSwitcher> createState() => _ImmersiveSwitcherState();
}

class _ImmersiveSwitcherState extends State<ImmersiveSwitcher>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _reveal;
  late bool _overlayMounted;

  Duration get _effectiveDuration =>
      widget.reduceMotion ? Duration.zero : widget.duration;

  @override
  void initState() {
    super.initState();
    _overlayMounted = widget.immersive;
    _controller = AnimationController(
      vsync: this,
      duration: _effectiveDuration,
      value: widget.immersive ? 1 : 0,
    )..addStatusListener(_onStatus);
    _reveal = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOutCubic,
      reverseCurve: Curves.easeInOutCubic,
    );
  }

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.dismissed || widget.immersive) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !widget.immersive && _overlayMounted) {
        setState(() => _overlayMounted = false);
      }
    });
  }

  @override
  void didUpdateWidget(ImmersiveSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.duration = _effectiveDuration;
    if (widget.immersive != oldWidget.immersive) {
      if (widget.immersive) _overlayMounted = true;
      // The editor under the overlay must not keep keyboard focus, otherwise
      // typing would edit a note the user can no longer see.
      FocusManager.instance.primaryFocus?.unfocus();
      if (widget.reduceMotion) {
        _controller.value = widget.immersive ? 1 : 0;
        if (!widget.immersive) _overlayMounted = false;
      } else {
        if (widget.immersive) {
          _controller.animateTo(1);
        } else {
          _controller.animateBack(0);
        }
      }
    } else if (widget.reduceMotion && !oldWidget.reduceMotion) {
      _controller.value = widget.immersive ? 1 : 0;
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
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(excluding: widget.immersive, child: widget.workspace),
        if (_overlayMounted)
          SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(1, 0),
              end: Offset.zero,
            ).animate(_reveal),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: DecoratedBox(
                decoration: BoxDecoration(
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.16),
                      blurRadius: 28,
                      offset: const Offset(-12, 0),
                    ),
                  ],
                ),
                child: widget.immersiveChild,
              ),
            ),
          ),
      ],
    );
  }
}
