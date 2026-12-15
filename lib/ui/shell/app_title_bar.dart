// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart' hide Text;
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';
import 'package:window_manager/window_manager.dart';

import '../../app/app_scope.dart';
import '../../app/app_state.dart';
import '../../core/platform_info.dart';
import '../assistant/assistant_widgets.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';
import 'window_controls.dart';

class AppTitleBar extends StatelessWidget {
  const AppTitleBar({
    super.key,
    required this.onSearch,
    required this.onNewNote,
    required this.onImportMedia,
    required this.onImportDocument,
  });

  final VoidCallback onSearch;
  final VoidCallback onNewNote;
  final VoidCallback onImportMedia;
  final VoidCallback onImportDocument;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final state = AppScope.stateOf(context);
    final platform = PlatformInfo.detect();
    final title = _sectionTitle(state.section);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Windows and Linux drop the native caption and get self-drawn controls,
    // which sit flush in the top-right corner; the toolbar shrinks to the
    // denser caption height those platforms use.
    final ownChrome = platform.drawsOwnWindowControls;
    final height = ownChrome ? 40.0 : 48.0;
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: palette.sidebar,
        border: Border(bottom: BorderSide(color: palette.border)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: platform.chromeKind == PlatformKind.macos
                ? 78
                : (ownChrome ? 12 : 14),
          ),
          if (platform.isDesktop)
            Expanded(
              child: DragToMoveArea(
                child: Row(
                  children: [
                    _brand(context),
                    const SizedBox(width: 14),
                    _breadcrumb(context, title),
                    const Spacer(),
                  ],
                ),
              ),
            )
          else
            Row(
              children: [
                _brand(context),
                const SizedBox(width: 10),
                _breadcrumb(context, title),
              ],
            ),
          _searchButton(context),
          const SizedBox(width: 8),
          _ActionIcon(
            icon: Icons.upload_file_outlined,
            tooltip: context.tr('导入文档'),
            onTap: onImportDocument,
          ),
          _ActionIcon(
            icon: Icons.movie_creation_outlined,
            tooltip: context.tr('音视频转笔记'),
            onTap: onImportMedia,
          ),
          _ActionIcon(
            icon: Icons.add_rounded,
            tooltip: context.tr('新建笔记'),
            onTap: onNewNote,
          ),
          const SizedBox(width: 2),
          _assistantToggle(context, state),
          SizedBox(width: ownChrome ? 6 : 8),
          _ActionIcon(
            icon: isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            tooltip: context.tr(isDark ? '切换到浅色主题' : '切换到深色主题'),
            onTap: () => _toggleTheme(context),
          ),
          // The caption buttons take the corner the native ones used to own,
          // so the action cluster is pulled inwards by their width.
          if (ownChrome) WindowControls(height: height),
          SizedBox(width: ownChrome ? 0 : 10),
        ],
      ),
    );
  }

  Widget _brand(BuildContext context) {
    final palette = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(7),
          child: Image.asset(
            'assets/images/app_icon@200h.png',
            width: 24,
            height: 24,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          'OpenNote',
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
            color: palette.textPrimary,
          ),
        ),
      ],
    );
  }

  Widget _breadcrumb(BuildContext context, String title) {
    final palette = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.chevron_right_rounded,
          size: 14,
          color: palette.textTertiary,
        ),
        const SizedBox(width: 2),
        Text(
          title,
          style: Theme.of(
            context,
          ).textTheme.labelMedium?.copyWith(color: palette.textSecondary),
        ),
      ],
    );
  }

  Widget _searchButton(BuildContext context) {
    final palette = context.palette;
    final isMac = PlatformInfo.detect().isApple;
    return Tooltip(
      message: context.tr('打开搜索与命令面板'),
      child: InkWell(
        onTap: onSearch,
        borderRadius: BorderRadius.circular(AppTokens.radiusFull),
        child: Container(
          width: 250,
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(AppTokens.radiusFull),
            border: Border.all(color: palette.border),
          ),
          child: Row(
            children: [
              Icon(Icons.search_rounded, size: 15, color: palette.textTertiary),
              const SizedBox(width: 6),
              Expanded(
                child: Transform.translate(
                  offset: const Offset(0, -2),
                  child: Text(
                    '搜索笔记 · 提问或 > 命令',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: palette.textTertiary,
                      fontSize: 10.5,
                      height: 1.15,
                      leadingDistribution: TextLeadingDistribution.even,
                    ),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: palette.surfaceSunken,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: palette.border),
                ),
                child: Text(
                  isMac ? '⌘K' : 'Ctrl K',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: palette.textTertiary,
                    fontSize: 9,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _assistantToggle(BuildContext context, AppState state) {
    final palette = context.palette;
    final active = state.assistantOpen && !state.immersive;
    return Tooltip(
      message: context.tr('Cici 助手'),
      child: InkWell(
        onTap: state.toggleAssistant,
        borderRadius: BorderRadius.circular(AppTokens.radiusFull),
        child: AnimatedContainer(
          duration: AppTokens.motionFast,
          height: 30,
          padding: const EdgeInsets.fromLTRB(4, 3, 9, 3),
          decoration: BoxDecoration(
            color: active ? palette.brandSoft : palette.surface,
            borderRadius: BorderRadius.circular(AppTokens.radiusFull),
            border: Border.all(
              color: active
                  ? palette.brand.withValues(alpha: 0.4)
                  : palette.border,
            ),
          ),
          child: Row(
            children: [
              const CiciAvatar(size: 22),
              const SizedBox(width: 6),
              Text(
                'Cici',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: active ? palette.brandStrong : palette.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _toggleTheme(BuildContext context) {
    final services = AppScope.servicesOf(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // The icon shows the action (sun in dark mode, moon in light mode), so the
    // button flips between the two concrete modes. "Follow system" remains
    // available in Settings → General.
    services.settings.patch(
      (settings) => settings.copyWith(themeMode: isDark ? 'light' : 'dark'),
    );
  }

  String _sectionTitle(AppSection section) => switch (section) {
    AppSection.notes => '笔记',
    AppSection.tasks => '任务',
    AppSection.automations => '自动化',
    AppSection.skills => '技能',
    AppSection.plugins => '扩展',
    AppSection.memory => '记忆',
    AppSection.settings => '设置',
  };
}

class _ActionIcon extends StatelessWidget {
  const _ActionIcon({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTokens.radiusSM),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon, size: 18, color: context.palette.textSecondary),
        ),
      ),
    );
  }
}
