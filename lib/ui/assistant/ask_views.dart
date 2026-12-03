// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;

import '../../agent/ask/ask_policy.dart';
import '../../app/app_scope.dart';
import '../../agent/harness/agent_types.dart';
import '../../domain/conversation.dart';
import '../../domain/note.dart';
import '../../domain/tool_call.dart';
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';
import '../notes/notes_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';
import 'chat_controller.dart';

/// One learning action in 问答 mode.
///
/// The label is what the transcript shows; the directive is what the model
/// receives. Keeping them apart means clicking 「考考我」 does not paste a long
/// instruction into the user's own message.
class AskLearningAction {
  const AskLearningAction({
    required this.label,
    required this.icon,
    required this.directive,
  });

  final String label;
  final IconData icon;
  final String directive;
}

/// The study loop: read → explain → check → connect.
class AskLearning {
  const AskLearning._();

  static const outline = AskLearningAction(
    label: '梳理这篇',
    icon: Icons.account_tree_outlined,
    directive:
        '用户点击了「梳理这篇」。请围绕当前打开的笔记，先给一句话主旨，'
        '再按逻辑顺序列出 3–6 个要点（可用小标题），在对应句子后标注 [S#] 出处；'
        '不要逐段复述原文。',
  );

  static const materialQuiz = AskLearningAction(
    label: '自测',
    icon: Icons.quiz_outlined,
    directive:
        '用户点击了「自测」。请根据当前笔记出 1 道题，一次只问这一题；'
        '不要提前给出答案，等用户回答后再判断、解释依据，并视情况出下一题。',
  );

  static const concepts = AskLearningAction(
    label: '关联概念',
    icon: Icons.hub_outlined,
    directive:
        '用户点击了「关联概念」。请从当前主题出发，结合笔记梳理 3–5 个相关概念及它们的关系，'
        '指出用户可能忽略的连接，并在最后给出 1–2 个可以继续追问的问题。',
  );

  static const simplify = AskLearningAction(
    label: '讲浅一点',
    icon: Icons.emoji_objects_outlined,
    directive:
        '用户点击了「讲浅一点」。请用更浅显的方式重讲你上一条回答：保留结论和 [S#] 引用，'
        '换一个生活化的类比，控制在 300 字以内。',
  );

  static const example = AskLearningAction(
    label: '举个例子',
    icon: Icons.lightbulb_outline_rounded,
    directive:
        '用户点击了「举个例子」。请针对上一条回答给一个具体例子，尽量来自用户笔记；'
        '说明这个例子对应哪条结论，并标注出处。',
  );

  static const followUpQuiz = AskLearningAction(
    label: '考考我',
    icon: Icons.school_outlined,
    directive:
        '用户点击了「考考我」。请根据上一条回答和相关笔记出 1 道题，一次只问这一题；'
        '不要提前给出答案，等用户回答后再判断、解释，再出下一题。',
  );

  static const recentSummary = AskLearningAction(
    label: '梳理最近所学',
    icon: Icons.auto_stories_outlined,
    directive:
        '用户想梳理最近所学的主题。请从系统检索到的笔记证据里选 1 个最相关的主题，'
        '先用 3 句话概括，再给 3 个关键点；证据不足时直接说明，不要编造。',
  );

  static const noteQuiz = AskLearningAction(
    label: '从笔记出题',
    icon: Icons.quiz_outlined,
    directive:
        '用户想从笔记里自测。请基于检索到的笔记证据出 1 道题，一次只问一题；'
        '不要提前给答案，等用户回答后再判断并说明依据。',
  );

  static const conceptMap = AskLearningAction(
    label: '串联相关概念',
    icon: Icons.hub_outlined,
    directive:
        '用户想串联相关概念。请从检索到的笔记里选 1 个主题，梳理 3–5 个概念和它们的关系，'
        '指出一个容易忽略的连接，并给 1 个继续追问的方向。',
  );

  static const review = AskLearningAction(
    label: '复习薄弱点',
    icon: Icons.replay_circle_filled_outlined,
    directive:
        '用户想做一次短复习。请基于最近更新的笔记，先列 3 个要点，再出 2 个问题；'
        '一次只问一个问题，等用户回答后再问下一个。',
  );

  /// Actions that attach to the current note.
  static const List<AskLearningAction> material = [
    outline,
    materialQuiz,
    concepts,
  ];

  /// Actions under the latest answer.
  static const List<AskLearningAction> followUps = [
    simplify,
    example,
    followUpQuiz,
    concepts,
  ];

  /// Conversation starters on an empty 问答 session.
  static const List<AskLearningAction> welcome = [
    recentSummary,
    noteQuiz,
    conceptMap,
    review,
  ];
}

/// The always-visible switch between 问答 (read the notes) and Agent (act).
///
/// It lives below the header instead of inside it: the two modes are a product
/// decision, not a small toggle, and the strip is where the mode explains what
/// it can and cannot touch.
class AskModeBar extends StatelessWidget {
  const AskModeBar({
    super.key,
    required this.chat,
    required this.notes,
    this.immersive = false,
  });

  final ChatController chat;
  final NotesController notes;
  final bool immersive;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: notes,
      builder: (context, _) {
        final palette = context.palette;
        final isAsk = chat.mode == AgentMode.ask;
        final muted = isAsk ? palette.textTertiary : palette.textSecondary;
        final reduceMotion = AppScope.servicesOf(
          context,
        ).settings.settings.reduceMotion;
        return Container(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: palette.border)),
          ),
          padding: EdgeInsets.fromLTRB(
            immersive ? 24 : 12,
            5,
            immersive ? 24 : 12,
            5,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1200),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth > 620;
                  return Row(
                    children: [
                      _ModeSwitch(
                        askSelected: isAsk,
                        reduceMotion: reduceMotion,
                        onAsk: () => chat.setMode(AgentMode.ask),
                        onAgent: () => chat.setMode(AgentMode.agent),
                      ),
                      const SizedBox(width: 10),
                      _BarDivider(),
                      const SizedBox(width: 9),
                      Icon(
                        isAsk
                            ? Icons.auto_stories_outlined
                            : Icons.edit_note_rounded,
                        size: 12,
                        color: muted,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '${notes.totalNotes} 篇笔记',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: muted,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (isAsk &&
                          wide &&
                          chat.streaming &&
                          chat.grounding == AskGrounding.notesOnly) ...[
                        const SizedBox(width: 10),
                        _BarNote(
                          icon: Icons.fact_check_outlined,
                          label: '核对引用后显示',
                          color: palette.info,
                        ),
                      ],
                      if (isAsk && wide && chat.liveEvidence.isNotEmpty) ...[
                        const SizedBox(width: 10),
                        _BarNote(
                          dot: true,
                          label: '本次 ${chat.liveEvidence.length} 段',
                          color: palette.textTertiary,
                        ),
                      ],
                      const Spacer(),
                      if (isAsk) ...[
                        _GroundingToggle(chat: chat),
                        const SizedBox(width: 8),
                        const _ReadOnlyBadge(),
                      ] else
                        const _WritableBadge(),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A single track holding both modes. One capsule reads as one control; two
/// detached pills read as two unrelated buttons and make the bar feel busy.
///
/// The selected pill is painted behind both segments so it can slide between
/// them. During the slide it widens and squashes slightly, then settles into
/// the target; with reduce-motion enabled it jumps straight there.
class _ModeSwitch extends StatefulWidget {
  const _ModeSwitch({
    required this.askSelected,
    required this.reduceMotion,
    required this.onAsk,
    required this.onAgent,
  });

  final bool askSelected;
  final bool reduceMotion;
  final VoidCallback onAsk;
  final VoidCallback onAgent;

  @override
  State<_ModeSwitch> createState() => _ModeSwitchState();
}

class _ModeSwitchState extends State<_ModeSwitch>
    with SingleTickerProviderStateMixin {
  static const _travelDuration = Duration(milliseconds: 380);

  late final AnimationController _controller;
  double _from = 0;
  double _to = 0;

  @override
  void initState() {
    super.initState();
    _to = widget.askSelected ? 0 : 1;
    _from = _to;
    _controller = AnimationController(
      vsync: this,
      duration: _travelDuration,
      value: 1,
    );
  }

  @override
  void didUpdateWidget(covariant _ModeSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.askSelected != widget.askSelected) {
      _from = _position;
      _to = widget.askSelected ? 0 : 1;
      if (widget.reduceMotion) {
        _controller.value = 1;
      } else {
        _controller.forward(from: 0);
      }
    } else if (widget.reduceMotion && !oldWidget.reduceMotion) {
      _controller.value = 1;
    }
  }

  double get _position {
    final eased = Curves.easeOutCubic.transform(_controller.value);
    return _from + (_to - _from) * eased;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final palette = context.palette;
        final baseStyle = Theme.of(
          context,
        ).textTheme.labelSmall!.copyWith(fontSize: 10.5);
        final textScaler = MediaQuery.textScalerOf(context);

        double measure(String text) {
          final painter = TextPainter(
            text: TextSpan(
              text: text,
              style: baseStyle.copyWith(fontWeight: FontWeight.w700),
            ),
            textDirection: TextDirection.ltr,
            textScaler: textScaler,
            maxLines: 1,
          )..layout();
          final width = painter.width;
          painter.dispose();
          return width;
        }

        final segmentWidth = math.max(measure('问答'), measure('Agent')) + 35;
        final scaledFont = textScaler.scale(10.5);
        final trackHeight = math.max(28.0, scaledFont * 1.35 + 12);
        final indicatorHeight = trackHeight - 4;
        final trackWidth = segmentWidth * 2 + 4;

        final direction = _to >= _from ? 1.0 : -1.0;
        final wave =
            math.sin(math.pi * _controller.value) * (_to - _from).abs();
        final indicatorWidth = segmentWidth * (1 + 0.14 * wave);
        final stretchedHeight = indicatorHeight * (1 - 0.08 * wave);
        final extra = indicatorWidth - segmentWidth;
        final left =
            2 +
            _position * segmentWidth -
            (direction > 0 ? extra * 0.2 : extra * 0.8);
        final accent = widget.askSelected ? palette.info : palette.brand;

        return SizedBox(
          width: trackWidth,
          height: trackHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color.alphaBlend(
                      palette.surfaceSunken.withValues(alpha: 0.72),
                      palette.surface,
                    ),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: palette.border.withValues(alpha: 0.9),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: left,
                top: (trackHeight - stretchedHeight) / 2,
                width: indicatorWidth,
                height: stretchedHeight,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color.alphaBlend(
                      accent.withValues(alpha: 0.13),
                      palette.surface,
                    ),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: accent.withValues(alpha: 0.30)),
                    boxShadow: [
                      BoxShadow(
                        color: accent.withValues(alpha: 0.10),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(2),
                child: Row(
                  children: [
                    _ModeSegment(
                      width: segmentWidth,
                      height: indicatorHeight,
                      selected: widget.askSelected,
                      icon: Icons.menu_book_rounded,
                      label: '问答',
                      accent: palette.info,
                      tooltip: '问答：以只读模式访问本地笔记，严格溯源引用，适合学习、查资料与深入研究',
                      onTap: widget.onAsk,
                    ),
                    _ModeSegment(
                      width: segmentWidth,
                      height: indicatorHeight,
                      selected: !widget.askSelected,
                      icon: Icons.bolt_rounded,
                      label: 'Agent',
                      accent: palette.brand,
                      tooltip: 'Agent：可读写笔记、任务和文件，适合执行任务',
                      onTap: widget.onAgent,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ModeSegment extends StatefulWidget {
  const _ModeSegment({
    required this.width,
    required this.height,
    required this.selected,
    required this.icon,
    required this.label,
    required this.accent,
    required this.tooltip,
    required this.onTap,
  });

  final double width;
  final double height;
  final bool selected;
  final IconData icon;
  final String label;
  final Color accent;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_ModeSegment> createState() => _ModeSegmentState();
}

class _ModeSegmentState extends State<_ModeSegment> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final selected = widget.selected;
    final foreground = selected
        ? widget.accent
        : (_hovered ? palette.textSecondary : palette.textTertiary);
    return Tooltip(
      message: context.tr(widget.tooltip),
      waitDuration: const Duration(milliseconds: 450),
      child: Semantics(
        button: true,
        selected: selected,
        label: widget.label,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: AppTokens.motionFast,
              curve: AppTokens.curveStandard,
              width: widget.width,
              height: widget.height,
              decoration: BoxDecoration(
                color: selected
                    ? Colors.transparent
                    : (_hovered
                          ? widget.accent.withValues(alpha: 0.08)
                          : Colors.transparent),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(widget.icon, size: 13, color: foreground),
                    const SizedBox(width: 4),
                    AnimatedDefaultTextStyle(
                      duration: AppTokens.motionFast,
                      curve: AppTokens.curveStandard,
                      style: Theme.of(context).textTheme.labelSmall!.copyWith(
                        color: foreground,
                        fontSize: 10.5,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                      child: Text(widget.label, maxLines: 1),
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

class _BarDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 13,
      color: context.palette.borderStrong.withValues(alpha: 0.65),
    );
  }
}

class _BarNote extends StatelessWidget {
  const _BarNote({
    required this.label,
    required this.color,
    this.icon,
    this.dot = false,
  });

  final String label;
  final Color color;
  final IconData? icon;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (dot)
          Container(
            width: 3,
            height: 3,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          )
        else if (icon != null)
          Icon(icon, size: 11, color: color),
        const SizedBox(width: 4),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(
            context,
          ).textTheme.labelSmall?.copyWith(color: color, fontSize: 9.5),
        ),
      ],
    );
  }
}

class _GroundingToggle extends StatefulWidget {
  const _GroundingToggle({required this.chat});

  final ChatController chat;

  @override
  State<_GroundingToggle> createState() => _GroundingToggleState();
}

class _GroundingToggleState extends State<_GroundingToggle> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final strict = widget.chat.grounding == AskGrounding.notesOnly;
    final accent = palette.info;
    final background = strict
        ? accent.withValues(alpha: _hovered ? 0.19 : 0.12)
        : (_hovered ? palette.surfaceSunken : palette.surface);
    return Tooltip(
      message: context.tr(
        strict
            ? '仅依据笔记：不使用模型自身知识；核对引用后整段显示，笔记没写到就说明缺口'
            : '笔记优先：笔记没覆盖时，允许通用知识并明确标注；点一下改成仅依据笔记',
      ),
      waitDuration: const Duration(milliseconds: 450),
      child: Semantics(
        button: true,
        toggled: strict,
        label: context.tr('仅依据笔记'),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => widget.chat.setGrounding(
              strict ? AskGrounding.notesFirst : AskGrounding.notesOnly,
            ),
            child: AnimatedContainer(
              duration: AppTokens.motionFast,
              curve: AppTokens.curveStandard,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(AppTokens.radiusFull),
                border: Border.all(
                  color: strict
                      ? accent.withValues(alpha: _hovered ? 0.55 : 0.38)
                      : palette.border,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    strict
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked,
                    size: 11,
                    color: strict ? accent : palette.textTertiary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    strict ? '仅依据笔记' : '笔记优先',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: strict ? accent : palette.textTertiary,
                      fontSize: 9.5,
                      fontWeight: strict ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ReadOnlyBadge extends StatelessWidget {
  const _ReadOnlyBadge();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: context.tr('问答模式只读：不会修改你的笔记'),
      waitDuration: const Duration(milliseconds: 450),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        decoration: BoxDecoration(
          color: palette.surface.withValues(alpha: 0.62),
          borderRadius: BorderRadius.circular(AppTokens.radiusFull),
          border: Border.all(color: palette.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.lock_outline_rounded,
              size: 10,
              color: palette.textTertiary,
            ),
            const SizedBox(width: 3),
            Text(
              '只读',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: palette.textTertiary,
                fontSize: 9.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WritableBadge extends StatelessWidget {
  const _WritableBadge();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: context.tr('Agent 可读写笔记、任务和文件；执行前会先说明计划'),
      waitDuration: const Duration(milliseconds: 450),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: palette.warning.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(AppTokens.radiusFull),
          border: Border.all(color: palette.warning.withValues(alpha: 0.28)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.edit_note_rounded, size: 11, color: palette.warning),
            const SizedBox(width: 4),
            Text(
              '可读写 · 工具',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: palette.warning,
                fontSize: 9.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The 问答 empty state: a study desk, not a task console.
class AskWelcomeView extends StatelessWidget {
  const AskWelcomeView({
    super.key,
    required this.notes,
    required this.attachNote,
    required this.onToggleAttach,
    required this.onAction,
    required this.onOpenNote,
  });

  final NotesController notes;
  final bool attachNote;
  final VoidCallback onToggleAttach;
  final ValueChanged<AskLearningAction> onAction;
  final ValueChanged<String> onOpenNote;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final note = notes.selected;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Column(
        children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: palette.info.withValues(alpha: 0.10),
              border: Border.all(color: palette.info.withValues(alpha: 0.28)),
            ),
            child: Icon(Icons.menu_book_rounded, size: 34, color: palette.info),
          ),
          const SizedBox(height: 14),
          Text(
            '今天想弄懂什么？',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${notes.totalNotes > 0 ? '只读模式访问你的 ${notes.totalNotes} 篇笔记，' : '只读模式访问你的笔记，'}\n'
            '先引用原文，再陪你把它讲透。',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: palette.textSecondary,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.lock_outline_rounded,
                size: 10,
                color: palette.textTertiary,
              ),
              const SizedBox(width: 3),
              Text(
                '只读模式 · 不会修改任何笔记',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.textTertiary,
                  fontSize: 9.5,
                ),
              ),
            ],
          ),
          if (note != null) ...[
            const SizedBox(height: 18),
            _StudyMaterialCard(
              note: note,
              attachNote: attachNote,
              onToggleAttach: onToggleAttach,
              onAction: onAction,
              onOpen: () => onOpenNote(note.id),
            ),
          ],
          const SizedBox(height: 18),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_rounded,
                        size: 12,
                        color: palette.info,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '学习动作',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: palette.textTertiary,
                          fontSize: 9.5,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    mainAxisExtent: 46,
                    children: [
                      for (final action in AskLearning.welcome)
                        _WelcomeAction(
                          action: action,
                          onTap: () => onAction(action),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StudyMaterialCard extends StatelessWidget {
  const _StudyMaterialCard({
    required this.note,
    required this.attachNote,
    required this.onToggleAttach,
    required this.onAction,
    required this.onOpen,
  });

  final Note note;
  final bool attachNote;
  final VoidCallback onToggleAttach;
  final ValueChanged<AskLearningAction> onAction;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          palette.info.withValues(alpha: 0.055),
          palette.surface,
        ),
        borderRadius: BorderRadius.circular(AppTokens.radiusMD),
        border: Border.all(color: palette.info.withValues(alpha: 0.24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_stories_outlined, size: 13, color: palette.info),
              const SizedBox(width: 5),
              Text(
                '学习材料',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.info,
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                ),
              ),
              const Spacer(),
              Tooltip(
                message: context.tr(
                  attachNote ? '本轮会把这篇笔记放进上下文' : '本轮不自动带上这篇笔记',
                ),
                child: InkWell(
                  onTap: onToggleAttach,
                  borderRadius: BorderRadius.circular(AppTokens.radiusFull),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          attachNote
                              ? Icons.push_pin_rounded
                              : Icons.push_pin_outlined,
                          size: 12,
                          color: attachNote
                              ? palette.info
                              : palette.textTertiary,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          attachNote ? '参考中' : '未参考',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: attachNote
                                ? palette.info
                                : palette.textTertiary,
                            fontSize: 9,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: context.tr('打开笔记'),
                onPressed: onOpen,
                icon: const Icon(Icons.open_in_new_rounded, size: 13),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 24,
                  height: 24,
                ),
                color: palette.textTertiary,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            note.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            '${note.content.length} 字符 · ${note.format.name}',
            style: theme.textTheme.labelSmall?.copyWith(
              color: palette.textTertiary,
              fontSize: 9.5,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final action in AskLearning.material)
                _MaterialAction(action: action, onTap: () => onAction(action)),
            ],
          ),
        ],
      ),
    );
  }
}

class _MaterialAction extends StatefulWidget {
  const _MaterialAction({required this.action, required this.onTap});

  final AskLearningAction action;
  final VoidCallback onTap;

  @override
  State<_MaterialAction> createState() => _MaterialActionState();
}

class _MaterialActionState extends State<_MaterialAction> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      onTap: widget.onTap,
      onHover: (hovered) => setState(() => _hovered = hovered),
      borderRadius: BorderRadius.circular(AppTokens.radiusFull),
      child: AnimatedContainer(
        duration: AppTokens.motionFast,
        curve: AppTokens.curveStandard,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: _hovered
              ? Color.alphaBlend(
                  palette.info.withValues(alpha: 0.10),
                  palette.surface,
                )
              : palette.surface,
          borderRadius: BorderRadius.circular(AppTokens.radiusFull),
          border: Border.all(
            color: palette.info.withValues(alpha: _hovered ? 0.50 : 0.25),
          ),
          boxShadow: _hovered
              ? [
                  BoxShadow(
                    color: palette.info.withValues(alpha: 0.12),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(widget.action.icon, size: 11.5, color: palette.info),
            const SizedBox(width: 4),
            Text(
              widget.action.label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: palette.info,
                fontSize: 9.5,
                fontWeight: _hovered ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WelcomeAction extends StatefulWidget {
  const _WelcomeAction({required this.action, required this.onTap});

  final AskLearningAction action;
  final VoidCallback onTap;

  @override
  State<_WelcomeAction> createState() => _WelcomeActionState();
}

class _WelcomeActionState extends State<_WelcomeAction> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: AppTokens.motionFast,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: _hovered
                ? palette.info.withValues(alpha: 0.09)
                : palette.surface,
            borderRadius: BorderRadius.circular(AppTokens.radiusMD),
            border: Border.all(
              color: _hovered
                  ? palette.info.withValues(alpha: 0.35)
                  : palette.border,
            ),
          ),
          child: Row(
            children: [
              Icon(widget.action.icon, size: 15, color: palette.info),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.action.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Icon(
                Icons.arrow_forward_rounded,
                size: 11,
                color: palette.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The actions under the newest answer. They are deliberately quiet: the
/// conversation is still the main surface, these are the next steps a tutor
/// would offer.
class StudyFollowUps extends StatelessWidget {
  const StudyFollowUps({super.key, required this.onAction});

  final ValueChanged<AskLearningAction> onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 2, 20, 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final action in AskLearning.followUps)
            _LearningChip(action: action, onTap: () => onAction(action)),
        ],
      ),
    );
  }
}

class _LearningChip extends StatefulWidget {
  const _LearningChip({required this.action, required this.onTap});

  final AskLearningAction action;
  final VoidCallback onTap;

  @override
  State<_LearningChip> createState() => _LearningChipState();
}

class _LearningChipState extends State<_LearningChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: AppTokens.motionFast,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: _hovered
                ? palette.info.withValues(alpha: 0.10)
                : palette.surfaceSunken,
            borderRadius: BorderRadius.circular(AppTokens.radiusFull),
            border: Border.all(
              color: _hovered
                  ? palette.info.withValues(alpha: 0.35)
                  : palette.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.action.icon,
                size: 11.5,
                color: _hovered ? palette.info : palette.textTertiary,
              ),
              const SizedBox(width: 4),
              Text(
                widget.action.label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: _hovered ? palette.info : palette.textSecondary,
                  fontSize: 9.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "These are the passages I am reading right now."
///
/// It appears while the answer streams, before the citation footer exists, so
/// the retrieval step is visible instead of happening invisibly.
class EvidenceShelf extends StatelessWidget {
  const EvidenceShelf({
    super.key,
    required this.citations,
    required this.weakCount,
    required this.onTap,
  });

  final List<Citation> citations;
  final int weakCount;
  final ValueChanged<Citation> onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final seen = <String>{};
    final unique = <(int, Citation)>[];
    for (var i = 0; i < citations.length; i++) {
      final citation = citations[i];
      if (!seen.add(citation.noteId)) continue;
      unique.add((i + 1, citation));
      if (unique.length >= 3) break;
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 4, 20, 2),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            palette.info.withValues(alpha: 0.05),
            palette.surface,
          ),
          borderRadius: BorderRadius.circular(AppTokens.radiusMD),
          border: Border.all(color: palette.info.withValues(alpha: 0.20)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.manage_search_rounded,
                  size: 13,
                  color: palette.info,
                ),
                const SizedBox(width: 5),
                Text(
                  '正在读你的笔记',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: palette.info,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${citations.length} 段'
                  '${weakCount > 0 ? ' · 含 $weakCount 段弱相关' : ''}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: palette.textTertiary,
                    fontSize: 9.5,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 5,
              runSpacing: 5,
              children: [
                for (final item in unique)
                  _SourceChip(
                    index: item.$1,
                    citation: item.$2,
                    onTap: () => onTap(item.$2),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SourceChip extends StatelessWidget {
  const _SourceChip({
    required this.index,
    required this.citation,
    required this.onTap,
  });

  final int index;
  final Citation citation;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final title = citation.title.trim();
    final short = title.length > 14 ? '${title.substring(0, 14)}…' : title;
    return Tooltip(
      message: citation.snippet,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTokens.radiusSM),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(AppTokens.radiusSM),
            border: Border.all(color: palette.border),
          ),
          child: Text(
            'S$index  $short',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: palette.textSecondary,
              fontSize: 9.5,
            ),
          ),
        ),
      ),
    );
  }
}

/// The wide 问答 layout: the conversation on the left, the study desk on the
/// right. It only appears in immersive mode, where there is room for it.
class AskStudyRail extends StatelessWidget {
  /// Fixed width shared with the reveal animation in the immersive layout.
  static const double railWidth = 288;

  const AskStudyRail({
    super.key,
    required this.chat,
    required this.notes,
    required this.onAction,
    required this.onCitation,
    required this.onOpenNote,
  });

  final ChatController chat;
  final NotesController notes;
  final ValueChanged<AskLearningAction> onAction;
  final ValueChanged<Citation> onCitation;
  final ValueChanged<String> onOpenNote;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final note = notes.selected;
    var citations = chat.liveEvidence;
    if (citations.isEmpty) {
      for (final message in chat.messages.reversed) {
        if (message.role == MessageRole.assistant &&
            message.citations.isNotEmpty) {
          citations = message.citations;
          break;
        }
      }
    }
    final sources = <String, Citation>{};
    for (final citation in citations) {
      sources.putIfAbsent(citation.noteId, () => citation);
    }
    final hasAnswer = chat.messages.any(
      (message) =>
          message.role == MessageRole.assistant &&
          message.content.trim().isNotEmpty,
    );
    return Container(
      width: railWidth,
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          palette.info.withValues(alpha: 0.035),
          palette.surface,
        ),
        border: Border(left: BorderSide(color: palette.border)),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.school_outlined, size: 15, color: palette.info),
                const SizedBox(width: 6),
                Text(
                  '学习台',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: palette.info.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(AppTokens.radiusFull),
                  ),
                  child: Text(
                    '只读',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: palette.info,
                      fontSize: 8.5,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              '学习材料',
              style: theme.textTheme.labelSmall?.copyWith(
                color: palette.textTertiary,
                fontSize: 9.5,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 6),
            if (note != null)
              _RailMaterialCard(note: note, onTap: () => onOpenNote(note.id))
            else
              Text(
                '打开一篇笔记，或直接提问。',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.textTertiary,
                ),
              ),
            const SizedBox(height: 14),
            Text(
              '学习动作',
              style: theme.textTheme.labelSmall?.copyWith(
                color: palette.textTertiary,
                fontSize: 9.5,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 4),
            for (final action
                in hasAnswer ? AskLearning.followUps : AskLearning.material)
              _RailAction(action: action, onTap: () => onAction(action)),
            const SizedBox(height: 12),
            Text(
              '本次来源',
              style: theme.textTheme.labelSmall?.copyWith(
                color: palette.textTertiary,
                fontSize: 9.5,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 5),
            if (sources.isEmpty)
              Text(
                '提问后会在这里列出引用。',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.textTertiary,
                ),
              )
            else
              for (final citation in sources.values.take(4))
                _RailSource(
                  citation: citation,
                  onTap: () => onCitation(citation),
                ),
            const SizedBox(height: 14),
            Text(
              '知识库 ${notes.totalNotes} 篇 · 本地只读',
              style: theme.textTheme.labelSmall?.copyWith(
                color: palette.textTertiary,
                fontSize: 9.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RailMaterialCard extends StatefulWidget {
  const _RailMaterialCard({required this.note, required this.onTap});

  final Note note;
  final VoidCallback onTap;

  @override
  State<_RailMaterialCard> createState() => _RailMaterialCardState();
}

class _RailMaterialCardState extends State<_RailMaterialCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    return Tooltip(
      message: context.tr('打开这篇笔记'),
      waitDuration: const Duration(milliseconds: 450),
      child: Semantics(
        button: true,
        label: '${context.tr('打开笔记')} ${widget.note.title}',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: AppTokens.motionFast,
              curve: AppTokens.curveStandard,
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _hovered
                    ? Color.alphaBlend(
                        palette.info.withValues(alpha: 0.045),
                        palette.surface,
                      )
                    : palette.surface,
                borderRadius: BorderRadius.circular(AppTokens.radiusMD),
                border: Border.all(
                  color: palette.info.withValues(alpha: _hovered ? 0.48 : 0.22),
                ),
                boxShadow: _hovered
                    ? [
                        BoxShadow(
                          color: palette.info.withValues(alpha: 0.10),
                          blurRadius: 10,
                          offset: const Offset(0, 2),
                        ),
                      ]
                    : null,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          widget.note.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      AnimatedOpacity(
                        duration: AppTokens.motionFast,
                        opacity: _hovered ? 1 : 0.45,
                        child: Icon(
                          Icons.open_in_new_rounded,
                          size: 11,
                          color: _hovered ? palette.info : palette.textTertiary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${widget.note.content.length} 字符 · 点击打开',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: _hovered ? palette.info : palette.textTertiary,
                      fontSize: 9.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RailSource extends StatefulWidget {
  const _RailSource({required this.citation, required this.onTap});

  final Citation citation;
  final VoidCallback onTap;

  @override
  State<_RailSource> createState() => _RailSourceState();
}

class _RailSourceState extends State<_RailSource> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: context.tr('打开引用片段'),
      waitDuration: const Duration(milliseconds: 450),
      child: Semantics(
        button: true,
        label: '${context.tr('打开引用片段')} ${widget.citation.title}',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: AppTokens.motionFast,
              curve: AppTokens.curveStandard,
              margin: const EdgeInsets.symmetric(vertical: 1),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
              decoration: BoxDecoration(
                color: _hovered
                    ? palette.info.withValues(alpha: 0.075)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(AppTokens.radiusSM),
              ),
              child: Row(
                children: [
                  Icon(Icons.article_outlined, size: 12, color: palette.info),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      widget.citation.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: _hovered
                            ? palette.textPrimary
                            : palette.textSecondary,
                      ),
                    ),
                  ),
                  AnimatedSlide(
                    duration: AppTokens.motionFast,
                    curve: AppTokens.curveStandard,
                    offset: _hovered ? const Offset(0.08, 0) : Offset.zero,
                    child: Icon(
                      Icons.chevron_right_rounded,
                      size: 13,
                      color: _hovered ? palette.info : palette.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RailAction extends StatefulWidget {
  const _RailAction({required this.action, required this.onTap});

  final AskLearningAction action;
  final VoidCallback onTap;

  @override
  State<_RailAction> createState() => _RailActionState();
}

class _RailActionState extends State<_RailAction> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: '${context.tr(widget.action.label)} · ${context.tr('基于当前对话')}',
      waitDuration: const Duration(milliseconds: 450),
      child: Semantics(
        button: true,
        label: context.tr(widget.action.label),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: AppTokens.motionFast,
              curve: AppTokens.curveStandard,
              margin: const EdgeInsets.symmetric(vertical: 1),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: _hovered
                    ? palette.info.withValues(alpha: 0.085)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(AppTokens.radiusSM),
                border: Border.all(
                  color: _hovered
                      ? palette.info.withValues(alpha: 0.18)
                      : Colors.transparent,
                ),
              ),
              child: Row(
                children: [
                  AnimatedContainer(
                    duration: AppTokens.motionFast,
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: palette.info.withValues(
                        alpha: _hovered ? 0.15 : 0.075,
                      ),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      widget.action.icon,
                      size: 13,
                      color: palette.info,
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      widget.action.label,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: _hovered
                            ? palette.textPrimary
                            : palette.textSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  AnimatedSlide(
                    duration: AppTokens.motionFast,
                    curve: AppTokens.curveStandard,
                    offset: _hovered ? const Offset(0.12, 0) : Offset.zero,
                    child: Icon(
                      Icons.arrow_forward_rounded,
                      size: 11,
                      color: _hovered ? palette.info : palette.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
