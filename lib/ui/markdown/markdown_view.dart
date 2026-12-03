// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart' hide Text;
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_highlight/flutter_highlight.dart';
import 'package:flutter_highlight/themes/atom-one-dark.dart';
import 'package:flutter_highlight/themes/github.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:markdown/markdown.dart' as md;

import '../../app/app_scope.dart';
import '../../core/text_tools.dart';
import '../components/app_toast.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';

class MarkdownView extends StatelessWidget {
  const MarkdownView({
    super.key,
    required this.data,
    this.noteId,
    this.selectable = true,
    this.onTapLink,
    this.padding = EdgeInsets.zero,
  });

  final String data;
  final String? noteId;
  final bool selectable;
  final void Function(String url)? onTapLink;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return MarkdownBody(
      data: data,
      selectable: selectable,
      fitContent: true,
      onTapLink: (text, href, title) {
        if (href != null) onTapLink?.call(href);
      },
      styleSheet: _styleSheet(context),
      sizedImageBuilder: (config) =>
          MarkdownImage(config: config, noteId: noteId),
      builders: {'pre': _CodeBlockBuilder(isDark: isDark, palette: palette)},
    );
  }

  MarkdownStyleSheet _styleSheet(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.palette;
    final body = theme.textTheme.bodyLarge ?? const TextStyle(fontSize: 15);
    return MarkdownStyleSheet(
      p: body.copyWith(height: 1.78, color: palette.noteText),
      a: body.copyWith(
        color: palette.brandStrong,
        decoration: TextDecoration.underline,
        decorationColor: palette.brand.withValues(alpha: 0.35),
      ),
      h1: theme.textTheme.displaySmall?.copyWith(
        fontSize: 27,
        height: 1.3,
        fontWeight: FontWeight.w700,
        color: palette.noteHeading,
      ),
      h1Padding: const EdgeInsets.only(top: 22, bottom: 8),
      h2: theme.textTheme.headlineMedium?.copyWith(
        fontSize: 21,
        height: 1.35,
        fontWeight: FontWeight.w600,
        color: palette.noteHeading,
      ),
      h2Padding: const EdgeInsets.only(top: 20, bottom: 6),
      h3: theme.textTheme.headlineSmall?.copyWith(
        fontSize: 17,
        height: 1.4,
        color: palette.noteHeading,
      ),
      h3Padding: const EdgeInsets.only(top: 16, bottom: 4),
      h4: theme.textTheme.titleMedium?.copyWith(
        fontSize: 15.5,
        color: palette.noteHeading,
      ),
      h4Padding: const EdgeInsets.only(top: 12, bottom: 4),
      h5: theme.textTheme.titleSmall?.copyWith(color: palette.noteHeading),
      h6: theme.textTheme.titleSmall?.copyWith(color: palette.textSecondary),
      em: body.copyWith(fontStyle: FontStyle.italic, color: palette.noteText),
      // Weight carries the emphasis; the colour only lifts a little above
      // the body so a dark-mode answer is not dotted with bright white words.
      strong: body.copyWith(
        fontWeight: FontWeight.w600,
        color: palette.noteStrong,
      ),
      del: body.copyWith(
        decoration: TextDecoration.lineThrough,
        color: palette.noteText,
      ),
      blockquote: body.copyWith(color: palette.textSecondary),
      blockquoteDecoration: BoxDecoration(
        color: palette.surfaceSunken,
        border: Border(left: BorderSide(color: palette.brand, width: 3)),
        borderRadius: BorderRadius.circular(8),
      ),
      blockquotePadding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      code: TextStyle(
        fontFamily: AppTokens.monoFamily,
        fontSize: 13,
        color: palette.brandStrong,
        backgroundColor: palette.surfaceSunken,
      ),
      codeblockPadding: EdgeInsets.zero,
      codeblockDecoration: BoxDecoration(
        color: palette.codeBackground,
        border: Border.all(color: palette.border),
        borderRadius: BorderRadius.circular(AppTokens.radiusMD),
      ),
      listBullet: body.copyWith(color: palette.brand),
      listIndent: 20,
      listBulletPadding: const EdgeInsets.only(right: 6),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.border)),
      ),
      tableHead: body.copyWith(
        fontWeight: FontWeight.w600,
        color: palette.noteStrong,
      ),
      tableBody: body.copyWith(fontSize: 13.5, color: palette.noteText),
      tableBorder: TableBorder.all(
        color: palette.border,
        width: 1,
        borderRadius: BorderRadius.circular(8),
      ),
      tableCellsPadding: const EdgeInsets.symmetric(
        horizontal: 10,
        vertical: 8,
      ),
      tableColumnWidth: const IntrinsicColumnWidth(),
      blockSpacing: 10,
      textAlign: WrapAlignment.start,
    );
  }
}

class _CodeBlockBuilder extends MarkdownElementBuilder {
  _CodeBlockBuilder({required this.isDark, required this.palette});

  final bool isDark;
  final AppPalette palette;

  @override
  bool isBlockElement() => true;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    md.Element? codeElement;
    for (final child in element.children ?? const <md.Node>[]) {
      if (child is md.Element) {
        codeElement = child;
        break;
      }
    }
    final code = codeElement?.textContent ?? element.textContent;
    final className = codeElement?.attributes['class'] ?? '';
    final match = RegExp(r'language-([\w+#-]+)').firstMatch(className);
    final language = match?.group(1)?.toLowerCase() ?? 'text';
    return _CodeBlock(
      code: code.replaceFirst(RegExp(r'\n$'), ''),
      language: language,
      theme: isDark ? atomOneDarkTheme : githubTheme,
      palette: palette,
    );
  }
}

class _CodeBlock extends StatelessWidget {
  const _CodeBlock({
    required this.code,
    required this.language,
    required this.theme,
    required this.palette,
  });

  final String code;
  final String language;
  final Map<String, TextStyle> theme;
  final AppPalette palette;

  static const _supported = {
    'dart',
    'javascript',
    'typescript',
    'python',
    'bash',
    'shell',
    'json',
    'yaml',
    'xml',
    'html',
    'css',
    'sql',
    'java',
    'kotlin',
    'swift',
    'go',
    'rust',
    'c',
    'cpp',
    'csharp',
    'markdown',
    'text',
    'diff',
    'graphql',
  };

  @override
  Widget build(BuildContext context) {
    final themeData = Theme.of(context);
    final effectiveLanguage = _supported.contains(language) ? language : 'text';
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: palette.codeBackground,
        border: Border.all(color: palette.border),
        borderRadius: BorderRadius.circular(AppTokens.radiusMD),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.border)),
            ),
            child: Row(
              children: [
                Icon(Icons.code_rounded, size: 14, color: palette.textTertiary),
                const SizedBox(width: 6),
                Text(
                  effectiveLanguage.toUpperCase(),
                  style: themeData.textTheme.labelSmall?.copyWith(
                    color: palette.textTertiary,
                    letterSpacing: 0.6,
                  ),
                ),
                const Spacer(),
                Tooltip(
                  message: context.tr('复制代码'),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: code));
                      AppToast.show(context, '代码已复制');
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(
                        Icons.copy_rounded,
                        size: 14,
                        color: palette.textTertiary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(14),
            child: HighlightView(
              code,
              language: effectiveLanguage,
              theme: theme,
              padding: EdgeInsets.zero,
              textStyle: TextStyle(
                fontFamily: AppTokens.monoFamily,
                fontSize: 13,
                height: 1.55,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class MarkdownImage extends StatelessWidget {
  const MarkdownImage({super.key, required this.config, this.noteId});

  final MarkdownImageConfig config;
  final String? noteId;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final uri = config.uri;
    final alt = config.alt ?? '';
    final maxWidth = config.width;
    final maxHeight = config.height;

    Widget child;
    if (uri.scheme == 'http' || uri.scheme == 'https') {
      if (uri.path.toLowerCase().endsWith('.svg')) {
        child = SvgPicture.network(
          uri.toString(),
          width: maxWidth,
          height: maxHeight,
          placeholderBuilder: (_) => _placeholder(palette, alt),
        );
      } else {
        child = CachedNetworkImage(
          imageUrl: uri.toString(),
          width: maxWidth,
          height: maxHeight,
          fit: BoxFit.contain,
          placeholder: (_, __) => _placeholder(palette, alt, loading: true),
          errorWidget: (_, __, ___) => _broken(palette, alt),
        );
      }
    } else if (uri.scheme == 'attachment' || uri.scheme == 'file') {
      final store = AppScope.servicesOf(context).attachmentStore;
      child = FutureBuilder<File?>(
        future: store.resolve(uri.toString()),
        builder: (context, snapshot) {
          final file = snapshot.data;
          if (snapshot.connectionState != ConnectionState.done) {
            return _placeholder(palette, alt, loading: true);
          }
          if (file == null) return _broken(palette, alt);
          if (file.path.toLowerCase().endsWith('.svg')) {
            return SvgPicture.file(file, width: maxWidth, height: maxHeight);
          }
          return Image.file(
            file,
            width: maxWidth,
            height: maxHeight,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => _broken(palette, alt),
          );
        },
      );
    } else {
      final store = AppScope.servicesOf(context).attachmentStore;
      child = FutureBuilder<File?>(
        future: store.resolve(uri.toString()),
        builder: (context, snapshot) {
          final file = snapshot.data;
          if (file == null) return _broken(palette, alt);
          return Image.file(
            file,
            width: maxWidth,
            height: maxHeight,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => _broken(palette, alt),
          );
        },
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: () => _openLightbox(context, child),
            child: MouseRegion(
              cursor: SystemMouseCursors.zoomIn,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppTokens.radiusMD),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: child,
                ),
              ),
            ),
          ),
          if (alt.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                alt,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: palette.textTertiary),
              ),
            ),
        ],
      ),
    );
  }

  Widget _placeholder(AppPalette palette, String alt, {bool loading = false}) {
    return Container(
      height: 140,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: palette.surfaceSunken,
        borderRadius: BorderRadius.circular(AppTokens.radiusMD),
      ),
      child: loading
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Text(
              alt.isEmpty ? '图片' : alt,
              style: TextStyle(color: palette.textTertiary, fontSize: 12),
            ),
    );
  }

  Widget _broken(AppPalette palette, String alt) {
    return Container(
      height: 120,
      padding: const EdgeInsets.all(16),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: palette.surfaceSunken,
        borderRadius: BorderRadius.circular(AppTokens.radiusMD),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.broken_image_outlined,
            size: 18,
            color: palette.textTertiary,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              alt.isEmpty ? '图片无法加载' : '图片无法加载：${TextTools.truncate(alt, 40)}',
              style: TextStyle(color: palette.textTertiary, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  void _openLightbox(BuildContext context, Widget child) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.82),
      builder: (context) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(40),
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                minScale: 0.6,
                maxScale: 5,
                child: Center(child: child),
              ),
            ),
            Positioned(
              right: 8,
              top: 8,
              child: IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, color: Colors.white),
                style: IconButton.styleFrom(
                  backgroundColor: Colors.black.withValues(alpha: 0.4),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
