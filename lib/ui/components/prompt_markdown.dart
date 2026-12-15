// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';

/// Markdown rendering shared by the update and announcement corner cards.
///
/// The content comes from the update feed, so links open outside the app and
/// the whole block stays inside a fixed height with a soft bottom fade.
class PromptMarkdown extends StatelessWidget {
  const PromptMarkdown({super.key, required this.data, this.maxHeight = 92});

  final String data;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: ClipRect(
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.black, Colors.black, Colors.transparent],
            stops: [0, 0.72, 1],
          ).createShader(bounds),
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 7),
            child: MarkdownBody(
              data: data,
              selectable: false,
              fitContent: true,
              onTapLink: (text, href, title) async {
                final uri = Uri.tryParse(href ?? '');
                if (uri != null) {
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                }
              },
              styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
                p: theme.textTheme.bodySmall?.copyWith(
                  color: palette.textSecondary,
                  height: 1.5,
                  fontSize: 11.5,
                ),
                h1: theme.textTheme.labelLarge?.copyWith(
                  fontSize: 12,
                  color: palette.textPrimary,
                ),
                h2: theme.textTheme.labelLarge?.copyWith(
                  fontSize: 12,
                  color: palette.textPrimary,
                ),
                h3: theme.textTheme.labelLarge?.copyWith(
                  fontSize: 11.5,
                  color: palette.textPrimary,
                ),
                listBullet: theme.textTheme.bodySmall?.copyWith(
                  color: palette.textSecondary,
                  height: 1.5,
                  fontSize: 11.5,
                ),
                code: theme.textTheme.bodySmall?.copyWith(
                  color: palette.textPrimary,
                  backgroundColor: palette.surface,
                  fontFamily: AppTokens.monoFamily,
                  fontSize: 10.5,
                ),
                a: theme.textTheme.bodySmall?.copyWith(
                  color: palette.brandStrong,
                  decoration: TextDecoration.underline,
                  fontSize: 11.5,
                ),
                blockSpacing: 5,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
