// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/widgets.dart' as widgets;

import '../../app/update_controller.dart';
import '../../domain/app_announcement.dart';
import '../common/formats.dart';
import '../i18n/app_localizations.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';
import 'app_text.dart';
import 'prompt_button_label.dart';
import 'prompt_markdown.dart';

/// The corner card used for feed announcements. It shares the update prompt's
/// footprint and surface, but keeps its own 「知道了」 / 「不再提醒」 actions so
/// acknowledging a notice never looks like dismissing a software update.
class AnnouncementPromptCard extends StatelessWidget {
  const AnnouncementPromptCard({super.key, required this.updates});

  final UpdateController updates;

  @override
  Widget build(BuildContext context) {
    final announcement = updates.currentAnnouncement;
    if (announcement == null) return const SizedBox.shrink();
    final palette = context.palette;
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
              child: _header(context, announcement),
            ),
            if (announcement.body.trim().isNotEmpty)
              _body(context, announcement),
            const SizedBox(height: 12),
            Divider(height: 1, color: palette.border),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 11, 12, 12),
              child: _footer(context),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, AppAnnouncement announcement) {
    final palette = context.palette;
    final date = announcement.publishedAt == null
        ? ''
        : Formats.date(announcement.publishedAt!);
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
            Icons.campaign_rounded,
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
                      '公告',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (announcement.version.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    _versionBadge(context, announcement.version),
                  ],
                ],
              ),
              if (announcement.title.trim().isNotEmpty) ...[
                const SizedBox(height: 2),
                widgets.Text(
                  announcement.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
              ],
              if (date.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  date,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: palette.textTertiary,
                    fontSize: 10.5,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 2),
        IconButton(
          onPressed: updates.acknowledgeAnnouncement,
          tooltip: context.tr('知道了'),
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

  Widget _versionBadge(BuildContext context, String version) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: palette.brandSoft,
        borderRadius: BorderRadius.circular(AppTokens.radiusFull),
      ),
      child: Text(
        'v$version',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: palette.brandStrong,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _body(BuildContext context, AppAnnouncement announcement) {
    final palette = context.palette;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
      decoration: BoxDecoration(
        color: palette.surfaceSunken,
        borderRadius: BorderRadius.circular(AppTokens.radiusMD),
        border: Border.all(color: palette.border.withValues(alpha: 0.7)),
      ),
      child: PromptMarkdown(data: announcement.body.trim(), maxHeight: 132),
    );
  }

  Widget _footer(BuildContext context) {
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton.icon(
          onPressed: updates.acknowledgeAnnouncement,
          icon: const Icon(Icons.check_rounded, size: 16),
          label: const PromptButtonLabel('知道了'),
          style: FilledButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            textStyle: Theme.of(context).textTheme.labelMedium,
          ),
        ),
        TextButton(
          onPressed: updates.muteAnnouncement,
          child: const PromptButtonLabel('不再提醒'),
        ),
      ],
    );
  }
}
