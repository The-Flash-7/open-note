// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import '../components/app_text.dart';

import '../../agent/harness/agent_types.dart';
import '../../app/app_scope.dart';
import '../../domain/attachment.dart';
import '../../domain/conversation.dart';
import '../../domain/tool_call.dart';
import '../common/formats.dart';
import '../components/app_toast.dart';
import '../i18n/app_localizations.dart';
import '../markdown/markdown_view.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';

class CiciAvatar extends StatelessWidget {
  const CiciAvatar({super.key, this.size = 32, this.showStatus = false});

  final double size;
  final bool showStatus;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: context.palette.brand.withValues(alpha: 0.35),
              width: 1.5,
            ),
            image: DecorationImage(
              image: AssetImage(
                isDark
                    ? 'assets/images/ai-assistant-panel/cici-avatar-dark.jpg'
                    : 'assets/images/ai-assistant-panel/cici-avatar-light.jpg',
              ),
              fit: BoxFit.cover,
            ),
          ),
        ),
        if (showStatus)
          Positioned(
            right: -1,
            bottom: -1,
            child: Container(
              width: size * 0.3,
              height: size * 0.3,
              decoration: BoxDecoration(
                color: context.palette.success,
                shape: BoxShape.circle,
                border: Border.all(color: context.palette.surface, width: 2),
              ),
            ),
          ),
      ],
    );
  }
}

class UserMessageBubble extends StatelessWidget {
  const UserMessageBubble({super.key, required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(48, 8, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
              decoration: BoxDecoration(
                color: palette.userBubble,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(18),
                  topRight: Radius.circular(6),
                  bottomLeft: Radius.circular(18),
                  bottomRight: Radius.circular(18),
                ),
                boxShadow: [
                  BoxShadow(
                    color: palette.brand.withValues(alpha: 0.18),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: SelectableText(
                message.content,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Colors.white,
                  height: 1.6,
                ),
              ),
            ),
            const SizedBox(height: 3),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _MessageCopyButton(text: message.content),
                const SizedBox(width: 4),
                Text(
                  Formats.time(message.createdAt),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: palette.textTertiary,
                    fontSize: 10,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Copies one bubble's body text, leaving out thinking, citations and tool
/// output so the clipboard matches what the user actually read.
class _MessageCopyButton extends StatefulWidget {
  const _MessageCopyButton({required this.text});

  final String text;

  @override
  State<_MessageCopyButton> createState() => _MessageCopyButtonState();
}

class _MessageCopyButtonState extends State<_MessageCopyButton> {
  bool _hovered = false;
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    final text = widget.text;
    if (text.trim().isEmpty) return;
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {
      return;
    }
    if (!mounted) return;
    setState(() => _copied = true);
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = false);
    });
    AppToast.show(context, '已复制', type: AppToastType.success);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = _copied
        ? palette.brandStrong
        : (_hovered ? palette.textSecondary : palette.textTertiary);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Tooltip(
        message: context.tr(_copied ? '已复制' : '复制'),
        waitDuration: const Duration(milliseconds: 500),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _copy,
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Icon(
              _copied ? Icons.check_rounded : Icons.copy_rounded,
              size: 12,
              color: color,
            ),
          ),
        ),
      ),
    );
  }
}

class AssistantMessageBubble extends StatelessWidget {
  const AssistantMessageBubble({
    super.key,
    required this.message,
    this.streaming = false,
    this.noteId,
    this.onCitationTap,
  });

  final ChatMessage message;
  final bool streaming;
  final String? noteId;
  final void Function(Citation citation)? onCitationTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final hasText = message.content.trim().isNotEmpty;
    final isError = message.status == MessageStatus.error;
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 10, 20, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const CiciAvatar(size: 30),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (message.thinking != null &&
                    message.thinking!.trim().isNotEmpty)
                  ThinkingDisclosure(text: message.thinking!),
                if (hasText)
                  Container(
                    padding: const EdgeInsets.fromLTRB(4, 2, 4, 2),
                    decoration: BoxDecoration(
                      color: isError
                          ? palette.danger.withValues(alpha: 0.06)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(AppTokens.radiusMD),
                    ),
                    child: MarkdownView(
                      data: message.content,
                      noteId: noteId,
                      onTapLink: (url) {},
                    ),
                  ),
                if (streaming && !hasText) const TypingDots(),
                if (message.artifacts.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  ArtifactRow(artifacts: message.artifacts),
                ],
                if (message.citations.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  CitationRow(
                    citations: message.citations,
                    onTap: onCitationTap,
                  ),
                ],
                if (message.meta['citationAudit'] is Map) ...[
                  const SizedBox(height: 6),
                  _CitationAuditBadge(
                    audit: (message.meta['citationAudit'] as Map)
                        .cast<String, Object?>(),
                  ),
                ],
                const SizedBox(height: 4),
                Row(
                  children: [
                    Text(
                      Formats.time(message.createdAt),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.textTertiary,
                        fontSize: 10,
                      ),
                    ),
                    if (!streaming && hasText) ...[
                      const SizedBox(width: 6),
                      _MessageCopyButton(text: message.content),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class ThinkingDisclosure extends StatefulWidget {
  const ThinkingDisclosure({super.key, required this.text});
  final String text;

  @override
  State<ThinkingDisclosure> createState() => _ThinkingDisclosureState();
}

class _ThinkingDisclosureState extends State<ThinkingDisclosure> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: InkWell(
        onTap: () => setState(() => _expanded = !_expanded),
        borderRadius: BorderRadius.circular(AppTokens.radiusSM),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: palette.surfaceSunken,
            borderRadius: BorderRadius.circular(AppTokens.radiusSM),
            border: Border.all(color: palette.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.psychology_alt_outlined,
                    size: 14,
                    color: palette.textTertiary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _expanded ? '思考过程' : '已思考',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: palette.textTertiary,
                    ),
                  ),
                  const Spacer(),
                  Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 14,
                    color: palette.textTertiary,
                  ),
                ],
              ),
              if (_expanded) ...[
                const SizedBox(height: 6),
                SelectableText(
                  widget.text.trim(),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: palette.textSecondary,
                    height: 1.55,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Files a tool produced during the turn (today: exported PDFs).
///
/// The agent already names the absolute path in its answer, but a path in prose
/// cannot be clicked. The chip opens the file and its trailing button reveals
/// it in Finder/Explorer, which is also how the user finds the exports folder
/// without knowing where the app stores it.
class ArtifactRow extends StatelessWidget {
  const ArtifactRow({super.key, required this.artifacts});

  final List<Artifact> artifacts;

  @override
  Widget build(BuildContext context) {
    final seen = <String>{};
    final unique = <Artifact>[];
    for (final artifact in artifacts) {
      final key = artifact.path ?? artifact.id;
      if (seen.add(key)) unique.add(artifact);
    }
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final artifact in unique.take(6))
          _ArtifactChip(artifact: artifact),
      ],
    );
  }
}

class _ArtifactChip extends StatelessWidget {
  const _ArtifactChip({required this.artifact});

  final Artifact artifact;

  IconData get _icon => switch (artifact.kind) {
    'pdf' => Icons.picture_as_pdf_outlined,
    'image' => Icons.image_outlined,
    'audio' => Icons.audiotrack_outlined,
    _ => Icons.insert_drive_file_outlined,
  };

  Future<void> _open(BuildContext context) async {
    final path = artifact.path;
    if (path == null || path.isEmpty) return;
    final ok = await AppScope.servicesOf(context).system.openPath(path);
    if (!ok && context.mounted) {
      AppToast.show(context, '打不开这个文件：$path', type: AppToastType.warning);
    }
  }

  Future<void> _reveal(BuildContext context) async {
    final path = artifact.path;
    if (path == null || path.isEmpty) return;
    final ok = await AppScope.servicesOf(context).system.revealPath(path);
    if (!ok && context.mounted) {
      AppToast.show(context, '找不到这个文件：$path', type: AppToastType.warning);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final label = artifact.title.isEmpty
        ? (artifact.path ?? '文件').split('/').last
        : artifact.title;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Tooltip(
        message: context.tr('点击打开\n${artifact.path ?? ''}'),
        waitDuration: const Duration(milliseconds: 500),
        child: Container(
          decoration: BoxDecoration(
            color: palette.surfaceSunken,
            borderRadius: BorderRadius.circular(AppTokens.radiusFull),
            border: Border.all(color: palette.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              InkWell(
                onTap: () => _open(context),
                borderRadius: BorderRadius.circular(AppTokens.radiusFull),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(9, 5, 6, 5),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(_icon, size: 13, color: palette.brandStrong),
                      const SizedBox(width: 5),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 200),
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: palette.textSecondary,
                                fontSize: 10.5,
                              ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Tooltip(
                message: context.tr('在访达中显示'),
                waitDuration: const Duration(milliseconds: 500),
                child: InkWell(
                  onTap: () => _reveal(context),
                  borderRadius: BorderRadius.circular(AppTokens.radiusFull),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(2, 5, 8, 5),
                    child: Icon(
                      Icons.folder_open_outlined,
                      size: 12,
                      color: palette.textTertiary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The result of the 问答 citation check: a quiet, auditable line under the
/// sources, visible without opening the note.
class _CitationAuditBadge extends StatelessWidget {
  const _CitationAuditBadge({required this.audit});

  final Map<String, Object?> audit;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final replaced = audit['replaced'] == true;
    final weakOnly = audit['weakOnly'] == true;
    final valid = (audit['valid'] as num?)?.toInt() ?? 0;
    final invalid = (audit['invalid'] as num?)?.toInt() ?? 0;
    final strict = audit['strict'] == true;
    final allowUncited = audit['allowUncited'] == true;
    final paragraphs = (audit['paragraphs'] as num?)?.toInt() ?? 0;
    final covered = (audit['coveredParagraphs'] as num?)?.toInt() ?? 0;
    final coverageLow = audit['coverageLow'] == true;
    final uncovered = (paragraphs - covered).clamp(0, paragraphs);

    late final Color color;
    late final IconData icon;
    late final String label;
    if (replaced) {
      color = palette.warning;
      icon = Icons.gpp_maybe_outlined;
      label = '严格模式已拦下 · 没有笔记引用';
    } else if (weakOnly) {
      color = palette.warning;
      icon = Icons.info_outline_rounded;
      label = '引用核对 · $valid 处，均为弱相关';
    } else if (strict && coverageLow) {
      color = palette.warning;
      icon = Icons.format_align_left_rounded;
      label = '引用核对 · $covered/$paragraphs 段有来源';
    } else if (valid > 0) {
      color = palette.success;
      icon = Icons.verified_outlined;
      label = '引用核对 · $valid 处来源可追溯';
    } else if (invalid > 0) {
      color = palette.warning;
      icon = Icons.link_off_rounded;
      label = '引用核对 · 已移除 $invalid 处无效编号';
    } else if (allowUncited) {
      color = palette.info;
      icon = Icons.help_outline_rounded;
      label = '本轮无需引用';
    } else {
      color = palette.textTertiary;
      icon = Icons.notes_rounded;
      label = '未标注笔记引用';
    }

    final tooltip = context.tr(
      strict
          ? '严格模式会核对回答里的 [S#]：没有非弱相关的笔记来源时，整段替换为缺口说明。'
          : '回答里的 [S#] 会与上方来源核对；无效编号会被移除。',
    );
    final coverageDetail = strict && coverageLow
        ? context.tr(
            '严格模式要求每个事实段落至少一个非弱相关的 [S#]；这段回答有 $uncovered 个事实段落没有标来源。答案保留，建议按段核对。',
          )
        : null;
    final detail =
        coverageDetail ??
        (allowUncited
            ? context.tr('出题、判题、时间或目录枚举等非事实性回合不强制引用；解释依据时仍会标来源。')
            : tooltip);
    return Tooltip(
      message: detail,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: color, fontSize: 9.5),
          ),
        ],
      ),
    );
  }
}

/// The notes an answer drew on, grouped per note.
///
/// One chip per note (the same note can be cited by several tool calls), with
/// the number of cited passages as a superscript. Hovering lists those passages
/// so the citation can be checked without opening the note; clicking opens it.
class CitationRow extends StatelessWidget {
  const CitationRow({super.key, required this.citations, this.onTap});
  final List<Citation> citations;
  final void Function(Citation citation)? onTap;

  @override
  Widget build(BuildContext context) {
    final grouped = <String, List<Citation>>{};
    for (final citation in citations) {
      if (citation.noteId.trim().isEmpty) continue;
      grouped.putIfAbsent(citation.noteId, () => []).add(citation);
    }
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final group in grouped.values.take(6))
          _CitationChip(
            citations: group,
            onTap: () => onTap?.call(group.first),
          ),
      ],
    );
  }
}

class _CitationChip extends StatefulWidget {
  const _CitationChip({required this.citations, required this.onTap});

  final List<Citation> citations;
  final VoidCallback onTap;

  @override
  State<_CitationChip> createState() => _CitationChipState();
}

class _CitationChipState extends State<_CitationChip> {
  static const double _popoverWidth = 286;

  final LayerLink _link = LayerLink();
  final GlobalKey _chipKey = GlobalKey();
  final OverlayPortalController _portal = OverlayPortalController();
  Timer? _timer;
  Alignment _targetAnchor = Alignment.topCenter;
  Alignment _followerAnchor = Alignment.bottomCenter;
  Offset _offset = const Offset(0, -8);

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  List<String> get _snippets {
    final snippets = <String>[];
    for (final citation in widget.citations) {
      final text = citation.snippet.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (text.isEmpty) continue;
      snippets.add(text.length > 90 ? '${text.substring(0, 90)}…' : text);
      if (snippets.length >= 4) break;
    }
    return snippets;
  }

  /// Titles often already carry 《》; wrapping them again read as 《《…》》.
  String get _quotedTitle {
    final title = widget.citations.first.title.trim();
    if (title.startsWith('《') && title.endsWith('》')) return title;
    return '《$title》';
  }

  /// Places the card above the chip when there is room, and slides it left or
  /// right so it never hangs off the window edge — the assistant panel is
  /// docked on the right, so a centered card would run past it.
  void _place() {
    final box = _chipKey.currentContext?.findRenderObject();
    final overlay = Overlay.of(context).context.findRenderObject();
    if (box is! RenderBox || overlay is! RenderBox || !box.hasSize) return;
    final origin = box.localToGlobal(Offset.zero, ancestor: overlay);
    final centerX = origin.dx + box.size.width / 2;
    final centerY = origin.dy + box.size.height / 2;
    final placeBelow = centerY <= 260;

    // 0 = centered, -1 = hug the left edge, 1 = hug the right edge.
    var horizontal = 0;
    if (centerX + _popoverWidth / 2 > overlay.size.width - 10) {
      horizontal = 1;
    } else if (centerX - _popoverWidth / 2 < 10) {
      horizontal = -1;
    }
    final dx = switch (horizontal) {
      1 => -(centerX + _popoverWidth / 2 - (overlay.size.width - 10)),
      -1 => 10 - (centerX - _popoverWidth / 2),
      _ => 0.0,
    };
    _targetAnchor = Alignment(horizontal.toDouble(), placeBelow ? 1 : -1);
    _followerAnchor = Alignment(horizontal.toDouble(), placeBelow ? -1 : 1);
    _offset = Offset(dx, placeBelow ? 8 : -8);
  }

  void _showSoon() {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 220), () {
      if (!mounted || _portal.isShowing) return;
      _place();
      _portal.show();
    });
  }

  void _hideSoon() {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 140), () {
      if (mounted) _portal.hide();
    });
  }

  void _cancelHide() => _timer?.cancel();

  void _hideNow() {
    _timer?.cancel();
    _portal.hide();
  }

  void _openNote() {
    _hideNow();
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final count = widget.citations.length;
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: _buildPopover,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => _showSoon(),
        onExit: (_) => _hideSoon(),
        child: CompositedTransformTarget(
          key: _chipKey,
          link: _link,
          child: InkWell(
            onTap: _openNote,
            borderRadius: BorderRadius.circular(AppTokens.radiusFull),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: palette.surfaceSunken,
                borderRadius: BorderRadius.circular(AppTokens.radiusFull),
                border: Border.all(color: palette.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.description_outlined,
                    size: 12,
                    color: palette.brandStrong,
                  ),
                  const SizedBox(width: 5),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 200),
                    child: Text(
                      widget.citations.first.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.textSecondary,
                        fontSize: 10.5,
                      ),
                    ),
                  ),
                  if (count > 1) ...[
                    const SizedBox(width: 4),
                    // Superscript badge: raised a little above the title's
                    // baseline so it reads as a footnote count.
                    Transform.translate(
                      offset: const Offset(0, -3),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 3.5,
                          vertical: 0.5,
                        ),
                        decoration: BoxDecoration(
                          color: palette.brandSoft,
                          borderRadius: BorderRadius.circular(
                            AppTokens.radiusFull,
                          ),
                        ),
                        child: Text(
                          '$count',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: palette.brandStrong,
                                fontSize: 8.5,
                                height: 1.1,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The hover card is a real surface, not a `Tooltip`: its "打开笔记" row has
  /// to be clickable, which a painted tooltip can never be.
  Widget _buildPopover(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final count = widget.citations.length;
    final snippets = _snippets;
    // The overlay lays its entry out with tight constraints; the Align turns
    // them loose so the follower (and the card) can shrink-wrap instead of
    // filling the whole window and anchoring from its bottom edge.
    return Align(
      alignment: Alignment.topLeft,
      child: CompositedTransformFollower(
        link: _link,
        showWhenUnlinked: false,
        targetAnchor: _targetAnchor,
        followerAnchor: _followerAnchor,
        offset: _offset,
        child: MouseRegion(
          onEnter: (_) => _cancelHide(),
          onExit: (_) => _hideSoon(),
          child: SizedBox(
            width: _popoverWidth,
            child: Material(
              color: palette.surfaceElevated,
              elevation: 8,
              shadowColor: Colors.black.withValues(alpha: 0.18),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTokens.radiusMD),
                side: BorderSide(color: palette.border),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$_quotedTitle引用了 $count 处',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        height: 1.4,
                      ),
                    ),
                    if (snippets.isNotEmpty) const SizedBox(height: 6),
                    for (final snippet in snippets)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          '· $snippet',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: palette.textSecondary,
                            fontSize: 10.5,
                            height: 1.5,
                          ),
                        ),
                      ),
                    const SizedBox(height: 2),
                    Divider(height: 1, color: palette.border),
                    InkWell(
                      onTap: _openNote,
                      borderRadius: BorderRadius.circular(AppTokens.radiusSM),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 2,
                          vertical: 7,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.north_east_rounded,
                              size: 13,
                              color: palette.brandStrong,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '打开笔记',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: palette.brandStrong,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ToolExecutionCard extends StatefulWidget {
  const ToolExecutionCard({
    super.key,
    required this.name,
    required this.label,
    required this.status,
    this.summary,
    this.running = false,
    this.expanded = false,
  });

  final String name;
  final String label;
  final String status;
  final String? summary;
  final bool running;
  final bool expanded;

  @override
  State<ToolExecutionCard> createState() => _ToolExecutionCardState();
}

class _ToolExecutionCardState extends State<ToolExecutionCard> {
  late bool _expanded = widget.expanded;

  void _toggle() => setState(() => _expanded = !_expanded);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final isError = widget.status == 'error' || widget.status == 'denied';
    final color = isError
        ? palette.danger
        : widget.running
        ? palette.accent
        : palette.success;
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 4, 20, 4),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: InkWell(
          onTap: _toggle,
          borderRadius: BorderRadius.circular(AppTokens.radiusMD),
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: palette.toolCard,
              borderRadius: BorderRadius.circular(AppTokens.radiusMD),
              border: Border.all(color: palette.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Icon(
                        widget.running
                            ? Icons.autorenew_rounded
                            : isError
                            ? Icons.error_outline_rounded
                            : Icons.check_circle_outline_rounded,
                        size: 15,
                        color: color,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.label,
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (widget.running)
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 1.6),
                      )
                    else
                      // Toggling on press instead of release: when a tap on
                      // the chevron re-lays out a tall card, the release can
                      // land on a different widget and the tap is cancelled,
                      // which read as "the button does nothing".
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: (_) => _toggle(),
                        onTap: () {},
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(6, 2, 2, 2),
                          child: Icon(
                            _expanded
                                ? Icons.expand_less_rounded
                                : Icons.expand_more_rounded,
                            size: 15,
                            color: palette.textTertiary,
                          ),
                        ),
                      ),
                  ],
                ),
                if (widget.summary != null &&
                    widget.summary!.trim().isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    widget.summary!,
                    maxLines: _expanded ? 12 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: palette.textSecondary,
                      fontSize: 11.5,
                      height: 1.5,
                    ),
                  ),
                ],
                if (_expanded && widget.running) ...[
                  const SizedBox(height: 6),
                  LinearProgressIndicator(
                    minHeight: 2,
                    backgroundColor: palette.border,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class TypingDots extends StatefulWidget {
  const TypingDots({super.key});

  @override
  State<TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<TypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (index) {
            final phase = (_controller.value - index * 0.18) % 1.0;
            final scale = 0.7 + (phase < 0.5 ? phase * 0.6 : (1 - phase) * 0.6);
            return Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Transform.scale(
                scale: scale,
                child: Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: palette.brand.withValues(alpha: 0.65),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            );
          }),
        );
      },
    );
  }
}

class CommitmentCard extends StatelessWidget {
  const CommitmentCard({
    super.key,
    required this.event,
    required this.onAccept,
    required this.onDismiss,
  });

  final DetectedEvent event;
  final VoidCallback onAccept;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final kindLabel = switch (event.kind) {
      'calendar' => '日历事件',
      'reminder' => '提醒',
      _ => '待办',
    };
    return Container(
      margin: const EdgeInsets.fromLTRB(40, 8, 20, 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.accentSoft,
        borderRadius: BorderRadius.circular(AppTokens.radiusMD),
        border: Border.all(color: palette.accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 15, color: palette.accent),
              const SizedBox(width: 6),
              Text(
                '发现一个$kindLabel',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: palette.warning,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(event.title, style: theme.textTheme.bodyMedium),
          if (event.at != null)
            Text(
              Formats.dateTime(event.at),
              style: theme.textTheme.bodySmall?.copyWith(
                color: palette.textSecondary,
              ),
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              FilledButton(
                onPressed: onAccept,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  textStyle: theme.textTheme.labelSmall,
                ),
                child: const Text('添加到任务'),
              ),
              const SizedBox(width: 8),
              TextButton(onPressed: onDismiss, child: const Text('忽略')),
            ],
          ),
        ],
      ),
    );
  }
}

class ApprovalCard extends StatelessWidget {
  const ApprovalCard({
    super.key,
    required this.request,
    required this.onApprove,
    required this.onApproveAlways,
    required this.onReject,
  });

  final ApprovalRequest request;
  final VoidCallback onApprove;
  final VoidCallback onApproveAlways;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(AppTokens.radiusLG),
        border: Border.all(color: palette.warning.withValues(alpha: 0.45)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.shield_outlined, size: 17, color: palette.warning),
              const SizedBox(width: 7),
              Text(
                '需要你的确认',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: palette.warning.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppTokens.radiusFull),
                ),
                child: Text(
                  request.tool.risk.name.toUpperCase(),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: palette.warning,
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Cici 想要执行「${request.tool.label}」：${request.reason}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: palette.textSecondary,
            ),
          ),
          if (request.argumentsPreview.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: palette.codeBackground,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: palette.border),
              ),
              child: SelectableText(
                request.argumentsPreview,
                style: TextStyle(
                  fontFamily: AppTokens.monoFamily,
                  fontSize: 10.5,
                  color: palette.textSecondary,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              FilledButton(onPressed: onApprove, child: const Text('允许本次')),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: onApproveAlways,
                child: const Text('始终允许'),
              ),
              const Spacer(),
              TextButton(
                onPressed: onReject,
                style: TextButton.styleFrom(foregroundColor: palette.danger),
                child: const Text('拒绝'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Cici is still working" strip pinned right above the composer.
///
/// A run can sit for a long time between visible changes — waiting for the
/// first token, or walking through a chain of tool calls. The transcript shows
/// that only if it is scrolled to the right place, so the strip keeps the
/// current step in view next to the input. It deliberately has no elapsed
/// clock: a counter invites watching the seconds, while the label already says
/// what is happening.
class RunStatusBar extends StatefulWidget {
  const RunStatusBar({super.key, required this.label});

  final String label;

  @override
  State<RunStatusBar> createState() => _RunStatusBarState();
}

class _RunStatusBarState extends State<RunStatusBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1900),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final base = palette.textSecondary;
    final highlight = palette.brandStrong;
    // No pill around it: a bordered capsule sitting right on top of the
    // composer read as a second input field. The mark and the lines of text
    // carry the state on their own.
    return Padding(
      padding: const EdgeInsets.only(left: 5, bottom: 6),
      child: Row(
        children: [
          RepaintBoundary(
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) => CustomPaint(
                size: const Size(16, 16),
                painter: _PageFlipPainter(
                  progress: _controller.value,
                  ink: palette.brandStrong,
                  paper: palette.brand,
                ),
              ),
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, child) {
                // A highlight band sweeping left to right: the same trick as a
                // skeleton loader, but slow and low-contrast so it reads as
                // "in progress" instead of "loading failed".
                final t = _controller.value;
                return ShaderMask(
                  blendMode: BlendMode.srcIn,
                  shaderCallback: (rect) => LinearGradient(
                    begin: Alignment(-1.9 + 3.8 * t, 0),
                    end: Alignment(-0.9 + 3.8 * t, 0),
                    colors: [base, base, highlight, base, base],
                    stops: const [0, 0.34, 0.5, 0.66, 1],
                  ).createShader(rect),
                  child: child,
                );
              },
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: base,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A small open book whose right page turns over the spine, then rests.
class _PageFlipPainter extends CustomPainter {
  const _PageFlipPainter({
    required this.progress,
    required this.ink,
    required this.paper,
  });

  final double progress;
  final Color ink;
  final Color paper;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w / 2;
    final outer = w * 0.08;
    final top = h * 0.21;
    final bottom = h * 0.85;
    // A shallow fold: a deep one turns the two pages into a bow tie.
    final spineTop = top + h * 0.045;
    final spineBottom = bottom - h * 0.045;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.0, w * 0.08)
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..color = ink.withValues(alpha: 0.9);
    final fill = Paint()..color = paper.withValues(alpha: 0.2);
    // The turning sheet is tinted harder than the two it covers, otherwise the
    // flip disappears at 16px and the mark looks like a static icon.
    final flipFill = Paint()..color = paper.withValues(alpha: 0.46);

    Path page(double edge) => Path()
      ..moveTo(cx, spineTop)
      ..lineTo(edge, top)
      ..lineTo(edge, bottom)
      ..lineTo(cx, spineBottom)
      ..close();

    final left = page(outer);
    final right = page(w - outer);
    canvas.drawPath(left, fill);
    canvas.drawPath(right, fill);
    canvas.drawPath(left, line);
    canvas.drawPath(right, line);
    canvas.drawLine(Offset(cx, spineTop), Offset(cx, spineBottom), line);

    // The turning page sweeps from the right edge to the left one; its free
    // edge follows the cosine of a half turn, so it never jumps sides.
    final turn = (progress / 0.62).clamp(0.0, 1.0);
    if (turn <= 0.002 || turn >= 0.998) return;
    final angle = turn * math.pi;
    final freeX = cx + (cx - outer) * math.cos(angle);
    if ((freeX - cx).abs() < 0.5) return;
    final lift = math.sin(angle) * h * 0.18;
    final flip = Path()
      ..moveTo(cx, spineTop)
      ..quadraticBezierTo((cx + freeX) / 2, top - lift, freeX, top + lift * 0.4)
      ..lineTo(freeX, bottom - lift * 0.4)
      ..quadraticBezierTo((cx + freeX) / 2, bottom + lift, cx, spineBottom)
      ..close();
    canvas.drawPath(flip, flipFill);
    canvas.drawPath(flip, line);
  }

  @override
  bool shouldRepaint(covariant _PageFlipPainter old) =>
      old.progress != progress || old.ink != ink || old.paper != paper;
}
