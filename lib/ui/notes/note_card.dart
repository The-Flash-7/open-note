// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart' hide Text;
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';

import '../../domain/note.dart';
import '../common/formats.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';

class NoteCard extends StatefulWidget {
  const NoteCard({
    super.key,
    required this.note,
    required this.selected,
    required this.onTap,
    this.onFavorite,
    this.onPin,
    this.onRestore,
    this.onDelete,
    this.trash = false,
    this.selectable = false,
    this.checked = false,
  });

  final NoteSummary note;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onFavorite;
  final VoidCallback? onPin;
  final VoidCallback? onRestore;
  final VoidCallback? onDelete;
  final bool trash;

  /// When true the card acts as a checkbox row for batch operations.
  final bool selectable;
  final bool checked;

  @override
  State<NoteCard> createState() => _NoteCardState();
}

class _NoteCardState extends State<NoteCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final note = widget.note;
    final selected = widget.selected;
    final highlighted = selected || widget.checked;
    // Animate between real surface colors instead of fading to
    // Colors.transparent: Flutter lerps toward transparent black, which makes
    // the card flash dark while the hover transition runs.
    final borderColor = highlighted
        ? palette.brand.withValues(alpha: 0.7)
        : _hovered
        ? palette.borderStrong
        : palette.sidebar;
    final background = highlighted
        ? palette.brandSoft
        : _hovered
        ? palette.hover
        : palette.sidebar;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: AppTokens.motionFast,
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 11),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(AppTokens.radiusMD),
            border: Border.all(color: borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.selectable)
                    Padding(
                      padding: const EdgeInsets.only(right: 9, top: 1),
                      child: AnimatedContainer(
                        duration: AppTokens.motionFast,
                        width: 18,
                        height: 18,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: widget.checked
                              ? palette.brand
                              : Colors.transparent,
                          border: Border.all(
                            color: widget.checked
                                ? palette.brand
                                : palette.borderStrong,
                            width: 1.4,
                          ),
                        ),
                        child: widget.checked
                            ? Icon(
                                Icons.check_rounded,
                                size: 13,
                                color: palette.onBrand,
                              )
                            : null,
                      ),
                    ),
                  Expanded(
                    child: Text(
                      note.title.trim().isEmpty ? '未命名笔记' : note.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: highlighted
                            ? palette.brandStrong
                            : palette.textPrimary,
                      ),
                    ),
                  ),
                  if (selected && !widget.selectable)
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Tooltip(
                        message: context.tr('再次点击收起笔记'),
                        child: Icon(
                          Icons.unfold_less_rounded,
                          size: 13,
                          color: palette.brand.withValues(alpha: 0.8),
                        ),
                      ),
                    ),
                  if (note.isPinned)
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Icon(
                        Icons.push_pin_rounded,
                        size: 13,
                        color: palette.accent,
                      ),
                    ),
                  if (note.isFavorite)
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Icon(
                        Icons.star_rounded,
                        size: 14,
                        color: palette.accent,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                note.preview.isEmpty ? '暂无内容' : note.preview,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: palette.textSecondary,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 5,
                      runSpacing: 4,
                      children: [
                        for (final tag in note.tags.take(3))
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: palette.brand.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(
                                AppTokens.radiusFull,
                              ),
                            ),
                            child: Text(
                              '#$tag',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: palette.brandStrong,
                                fontSize: 10,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _formatBadge(note.format),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: palette.textTertiary,
                      fontSize: 9.5,
                      letterSpacing: 0.4,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    Formats.relativeTime(note.updatedAt),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: palette.textTertiary,
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatBadge(NoteFormat format) => switch (format) {
    NoteFormat.markdown => 'MD',
    NoteFormat.plainText => 'TXT',
    NoteFormat.code => 'CODE',
  };
}
