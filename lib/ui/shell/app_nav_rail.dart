// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart' hide Text;
import '../components/app_text.dart';
import '../components/update_prompt.dart';

import '../../app/app_scope.dart';
import '../../app/app_state.dart';
import '../i18n/app_localizations.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';

class AppNavRail extends StatelessWidget {
  const AppNavRail({super.key, required this.onOpenAssistant});

  final VoidCallback onOpenAssistant;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final state = AppScope.stateOf(context);
    final updates = AppScope.servicesOf(context).updates;
    return Container(
      width: AppTokens.navRailWidth,
      decoration: BoxDecoration(
        color: palette.sidebar,
        border: Border(right: BorderSide(color: palette.border)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 14),
          for (final item in _items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: _NavButton(
                icon: item.icon,
                label: AppLocalizations.translateNavigationLabel(
                  context,
                  item.label,
                ),
                selected: state.section == item.section,
                onTap: () => state.setSection(item.section),
              ),
            ),
          const Spacer(),
          _CiciButton(onTap: onOpenAssistant),
          const SizedBox(height: 8),
          AnimatedBuilder(
            animation: updates,
            builder: (context, _) => _NavButton(
              icon: Icons.settings_outlined,
              label: '设置',
              selected: state.section == AppSection.settings,
              showDot: updates.hasPendingUpdate,
              onTap: () => state.setSection(AppSection.settings),
            ),
          ),
          const SizedBox(height: 14),
        ],
      ),
    );
  }

  List<({AppSection section, IconData icon, String label})>
  get _items => const [
    (
      section: AppSection.notes,
      icon: Icons.sticky_note_2_outlined,
      label: '笔记',
    ),
    (section: AppSection.tasks, icon: Icons.checklist_rounded, label: '任务'),
    (section: AppSection.automations, icon: Icons.bolt_rounded, label: '自动化'),
    (
      section: AppSection.skills,
      icon: Icons.auto_awesome_outlined,
      label: '技能',
    ),
    (section: AppSection.plugins, icon: Icons.extension_outlined, label: '扩展'),
    (
      section: AppSection.memory,
      icon: Icons.psychology_alt_outlined,
      label: '记忆',
    ),
  ];
}

class _NavButton extends StatefulWidget {
  const _NavButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.showDot = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool showDot;
  final VoidCallback onTap;

  @override
  State<_NavButton> createState() => _NavButtonState();
}

class _NavButtonState extends State<_NavButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      label: widget.label,
      button: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: AppTokens.motionFast,
            width: 52,
            height: 46,
            decoration: BoxDecoration(
              color: widget.selected
                  ? palette.brandSoft
                  : _hovered
                  ? palette.hover
                  : palette.sidebar,
              borderRadius: BorderRadius.circular(AppTokens.radiusMD),
              border: widget.selected
                  ? Border.all(color: palette.brand.withValues(alpha: 0.25))
                  : null,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Icon(
                      widget.icon,
                      size: 20,
                      color: widget.selected
                          ? palette.brandStrong
                          : palette.textSecondary,
                    ),
                    if (widget.showDot)
                      Positioned(
                        top: -2,
                        right: -4,
                        child: UpdateDot(
                          size: 7,
                          ringColor: widget.selected
                              ? palette.brandSoft
                              : palette.sidebar,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  widget.label,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    fontSize: 9,
                    color: widget.selected
                        ? palette.brandStrong
                        : palette.textTertiary,
                    fontWeight: widget.selected
                        ? FontWeight.w600
                        : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CiciButton extends StatefulWidget {
  const _CiciButton({required this.onTap});
  final VoidCallback onTap;

  @override
  State<_CiciButton> createState() => _CiciButtonState();
}

class _CiciButtonState extends State<_CiciButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      label: 'Cici 助手',
      button: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: AppTokens.motionFast,
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _hovered ? palette.brandSoft : palette.sidebar,
              border: Border.all(
                color: _hovered
                    ? palette.brand.withValues(alpha: 0.4)
                    : palette.sidebar,
              ),
            ),
            padding: const EdgeInsets.all(5),
            child: ClipOval(
              child: Image.asset(
                Theme.of(context).brightness == Brightness.dark
                    ? 'assets/images/ai-assistant-panel/cici-avatar-dark.jpg'
                    : 'assets/images/ai-assistant-panel/cici-avatar-light.jpg',
                fit: BoxFit.cover,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
