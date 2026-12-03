// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/update_controller.dart';
import '../../domain/app_release.dart';
import '../common/formats.dart';
import '../i18n/app_localizations.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';
import 'app_text.dart';

/// A small unread marker for Settings and navigation entries.
class UpdateDot extends StatelessWidget {
  const UpdateDot({super.key, this.size = 7, this.ringColor});

  final double size;

  /// Set when the dot sits on top of an icon. The ring separates it from the
  /// icon strokes instead of letting the two colours collide.
  final Color? ringColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: context.palette.brand,
        shape: BoxShape.circle,
        border: ringColor == null
            ? null
            : Border.all(color: ringColor!, width: 1.5),
      ),
    );
  }
}

/// The corner card shown as soon as a newer release is found. It is not modal:
/// the user can keep reading and working while it is visible, and can hide it
/// with 「稍后」 without losing the navigation dots or the About entry.
class UpdatePromptCard extends StatelessWidget {
  const UpdatePromptCard({super.key, required this.updates});

  final UpdateController updates;

  @override
  Widget build(BuildContext context) {
    final release = updates.release;
    if (release == null) return const SizedBox.shrink();
    final palette = context.palette;
    final state = updates.state;
    return Material(
      color: Colors.transparent,
      child: Container(
        decoration: BoxDecoration(
          color: palette.surfaceElevated,
          borderRadius: BorderRadius.circular(AppTokens.radiusLG),
          border: Border.all(
            color: palette.borderStrong.withValues(alpha: 0.75),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.18),
              blurRadius: 32,
              spreadRadius: -6,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 10, 12),
              child: _header(context, release),
            ),
            _notes(context, release),
            const SizedBox(height: 12),
            Divider(height: 1, color: palette.border),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 11, 12, 12),
              child: _footer(context, release, state),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, AppRelease release) {
    final palette = context.palette;
    final size = release.assetSize > 0
        ? ' · ${(release.assetSize / 1024 / 1024).toStringAsFixed(1)} MB'
        : '';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: palette.brandSoft,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            Icons.system_update_alt_rounded,
            size: 21,
            color: palette.brandStrong,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      '发现新版本',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: palette.brandSoft,
                      borderRadius: BorderRadius.circular(AppTokens.radiusFull),
                    ),
                    child: Text(
                      'v${release.version}',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.brandStrong,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                '${Formats.date(release.publishedAt)}$size',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: palette.textTertiary,
                  fontSize: 10.5,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 2),
        IconButton(
          onPressed: updates.dismissUpdatePrompt,
          tooltip: context.tr('稍后'),
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.all(4),
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          icon: Icon(
            Icons.close_rounded,
            size: 17,
            color: palette.textTertiary,
          ),
        ),
      ],
    );
  }

  Widget _notes(BuildContext context, AppRelease release) {
    final palette = context.palette;
    final notes = release.notes.trim();
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
      decoration: BoxDecoration(
        color: palette.surfaceSunken,
        borderRadius: BorderRadius.circular(AppTokens.radiusMD),
        border: Border.all(color: palette.border.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '更新内容',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: palette.textTertiary,
              fontSize: 10,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(height: 4),
          if (notes.isEmpty)
            Text(
              '这个版本没有附加说明。',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: palette.textSecondary,
                height: 1.5,
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 92),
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
                      data: notes,
                      selectable: false,
                      fitContent: true,
                      onTapLink: (text, href, title) async {
                        final uri = Uri.tryParse(href ?? '');
                        if (uri != null) {
                          await launchUrl(
                            uri,
                            mode: LaunchMode.externalApplication,
                          );
                        }
                      },
                      styleSheet:
                          MarkdownStyleSheet.fromTheme(
                            Theme.of(context),
                          ).copyWith(
                            p: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: palette.textSecondary,
                              height: 1.5,
                              fontSize: 11.5,
                            ),
                            h1: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(
                                  fontSize: 12,
                                  color: palette.textPrimary,
                                ),
                            h2: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(
                                  fontSize: 12,
                                  color: palette.textPrimary,
                                ),
                            h3: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(
                                  fontSize: 11.5,
                                  color: palette.textPrimary,
                                ),
                            listBullet: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: palette.textSecondary,
                                  height: 1.5,
                                  fontSize: 11.5,
                                ),
                            code: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: palette.textPrimary,
                                  backgroundColor: palette.surface,
                                  fontFamily: AppTokens.monoFamily,
                                  fontSize: 10.5,
                                ),
                            a: Theme.of(context).textTheme.bodySmall?.copyWith(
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
            ),
        ],
      ),
    );
  }

  Widget _footer(BuildContext context, AppRelease release, UpdateState state) {
    if (state == UpdateState.downloading) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LinearProgressIndicator(
            value: updates.totalBytes > 0 ? updates.progress : null,
            minHeight: 5,
            borderRadius: BorderRadius.circular(AppTokens.radiusFull),
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              Expanded(
                child: Text(
                  _downloadLabel(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: context.palette.textSecondary,
                    fontSize: 10.5,
                  ),
                ),
              ),
              TextButton(
                onPressed: updates.cancelDownload,
                child: const Text('取消'),
              ),
            ],
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (state == UpdateState.downloaded) ...[
          _statusLine(
            context,
            icon: Icons.check_circle_rounded,
            color: context.palette.success,
            text: updates.installerOpened ? '安装包已下载并交给系统打开。' : '安装包已下载，可以打开安装。',
          ),
          const SizedBox(height: 9),
        ] else if (state == UpdateState.error &&
            updates.error != null &&
            release.hasInstaller) ...[
          _statusLine(
            context,
            icon: Icons.error_outline_rounded,
            color: context.palette.danger,
            text: updates.error!,
          ),
          const SizedBox(height: 9),
        ] else if (state == UpdateState.available && updates.error != null) ...[
          _statusLine(
            context,
            icon: Icons.info_outline_rounded,
            color: context.palette.warning,
            text: updates.error!,
          ),
          const SizedBox(height: 9),
        ],
        Wrap(
          spacing: 4,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: _actions(context, release, state),
        ),
      ],
    );
  }

  List<Widget> _actions(
    BuildContext context,
    AppRelease release,
    UpdateState state,
  ) {
    if (state == UpdateState.downloaded) {
      return [
        FilledButton.icon(
          onPressed: updates.openDownloaded,
          icon: const Icon(Icons.folder_open_rounded, size: 16),
          label: const Text('打开安装包'),
          style: _primaryStyle(context),
        ),
        TextButton(
          onPressed: updates.dismissUpdatePrompt,
          child: const Text('稍后'),
        ),
        if (release.htmlUrl.isNotEmpty)
          TextButton(
            onPressed: updates.openReleasePage,
            child: const Text('发布页'),
          ),
      ];
    }
    if (state == UpdateState.error && release.hasInstaller) {
      return [
        FilledButton.icon(
          onPressed: updates.downloadAndInstall,
          icon: const Icon(Icons.refresh_rounded, size: 16),
          label: const Text('重试下载'),
          style: _primaryStyle(context),
        ),
        TextButton(
          onPressed: updates.dismissUpdatePrompt,
          child: const Text('稍后'),
        ),
        if (release.htmlUrl.isNotEmpty)
          TextButton(
            onPressed: updates.openReleasePage,
            child: const Text('发布页'),
          ),
      ];
    }
    if (!release.hasInstaller) {
      return [
        FilledButton.icon(
          onPressed: updates.openReleasePage,
          icon: const Icon(Icons.open_in_new_rounded, size: 16),
          label: const Text('打开发布页'),
          style: _primaryStyle(context),
        ),
        TextButton(
          onPressed: updates.dismissUpdatePrompt,
          child: const Text('稍后'),
        ),
      ];
    }
    return [
      FilledButton.icon(
        onPressed: updates.downloadAndInstall,
        icon: const Icon(Icons.download_rounded, size: 16),
        label: const Text('下载并安装'),
        style: _primaryStyle(context),
      ),
      TextButton(
        onPressed: updates.dismissUpdatePrompt,
        child: const Text('稍后'),
      ),
      if (release.htmlUrl.isNotEmpty)
        TextButton(
          onPressed: updates.openReleasePage,
          child: const Text('发布页'),
        ),
    ];
  }

  Widget _statusLine(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required String text,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              height: 1.45,
              fontSize: 10.5,
            ),
          ),
        ),
      ],
    );
  }

  ButtonStyle _primaryStyle(BuildContext context) => FilledButton.styleFrom(
    visualDensity: VisualDensity.compact,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
    textStyle: Theme.of(context).textTheme.labelMedium,
  );

  String _downloadLabel() {
    final percent = (updates.progress * 100).clamp(0, 100).round();
    final speed = updates.speedMbps > 0
        ? ' · ${updates.speedMbps.toStringAsFixed(1)} MB/s'
        : '';
    if (updates.totalBytes <= 0) return '正在下载$speed';
    final received = (updates.receivedBytes / 1024 / 1024).toStringAsFixed(1);
    final total = (updates.totalBytes / 1024 / 1024).toStringAsFixed(1);
    return '下载中 $percent% · $received / $total MB$speed';
  }
}
