// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart' hide Text;
import '../components/app_text.dart';
import '../components/update_prompt.dart';

import '../../app/app_scope.dart';
import '../../app/app_state.dart';
import '../../core/app_info.dart';
import '../automation/automations_page.dart';
import '../memory/memory_page.dart';
import '../media/media_import_wizard.dart';
import '../notes/document_import_dialog.dart';
import '../plugins/plugins_page.dart';
import '../settings/settings_page.dart';
import '../skills/skills_page.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';

class MorePage extends StatelessWidget {
  const MorePage({super.key, required this.appState});
  final AppState appState;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final updates = AppScope.servicesOf(context).updates;
    return AnimatedBuilder(
      animation: updates,
      builder: (context, _) {
        final items =
            <
              ({
                IconData icon,
                String title,
                String subtitle,
                Widget page,
                bool showDot,
              })
            >[
              (
                icon: Icons.auto_awesome_outlined,
                title: '技能中心',
                subtitle: '领域工作流，按需加载',
                page: const SkillsPage(),
                showDot: false,
              ),
              (
                icon: Icons.extension_outlined,
                title: '扩展与插件',
                subtitle: 'HTTP 工具、MCP 服务、技能包',
                page: const PluginsPage(),
                showDot: false,
              ),
              (
                icon: Icons.psychology_alt_outlined,
                title: '记忆中心',
                subtitle: 'Cici 对你的长期理解',
                page: const MemoryPage(),
                showDot: false,
              ),
              (
                icon: Icons.bolt_rounded,
                title: '自动化',
                subtitle: '按计划或事件运行 Agent',
                page: const AutomationsPage(),
                showDot: false,
              ),
              (
                icon: Icons.settings_outlined,
                title: '设置',
                subtitle: 'AI 服务、检索、安全与数据',
                page: SettingsPage(appState: appState),
                showDot: updates.hasPendingUpdate,
              ),
            ];
        return ColoredBox(
          color: palette.canvas,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 30),
            children: [
              Text('更多', style: Theme.of(context).textTheme.displaySmall),
              const SizedBox(height: 4),
              Text(
                '管理 Agent 的能力、记忆与扩展',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: palette.textSecondary),
              ),
              const SizedBox(height: 16),
              for (final item in items) ...[
                InkWell(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (context) => Scaffold(
                        appBar: AppBar(title: Text(item.title)),
                        body: item.page,
                      ),
                    ),
                  ),
                  borderRadius: BorderRadius.circular(AppTokens.radiusMD),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(AppTokens.radiusMD),
                      border: Border.all(color: palette.border),
                    ),
                    child: Row(
                      children: [
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: palette.brandSoft,
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Icon(
                                item.icon,
                                size: 19,
                                color: palette.brandStrong,
                              ),
                            ),
                            if (item.showDot)
                              Positioned(
                                top: -2,
                                right: -2,
                                child: UpdateDot(
                                  size: 8,
                                  ringColor: palette.surface,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.title,
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              Text(
                                item.subtitle,
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(color: palette.textTertiary),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: palette.textTertiary,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () =>
                        showDocumentImportDialog(context, appState: appState),
                    icon: const Icon(Icons.upload_file_rounded, size: 17),
                    label: const Text('导入文档'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => showMediaImportWizard(context),
                    icon: const Icon(Icons.movie_creation_outlined, size: 17),
                    label: const Text('音视频转笔记'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '${AppInfo.label} · Agent Harness',
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
              ),
            ],
          ),
        );
      },
    );
  }
}
