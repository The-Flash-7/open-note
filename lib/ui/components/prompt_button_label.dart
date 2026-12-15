// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart' hide Text;

import 'app_text.dart';

/// Button label for the small update and announcement cards.
///
/// Flutter centers the line box, but Noto Sans SC's CJK glyphs sit a little
/// below that center in compact buttons. The optical correction keeps the
/// text aligned with the icon and the visual middle of the button without
/// changing the button's layout or tappable area.
class PromptButtonLabel extends StatelessWidget {
  const PromptButtonLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final fontSize = DefaultTextStyle.of(context).style.fontSize ?? 13.5;
    final offset = MediaQuery.textScalerOf(context).scale(fontSize * 0.125);
    return Transform.translate(offset: Offset(0, -offset), child: Text(text));
  }
}
