// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' hide Text;
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/app_scope.dart';
import '../../domain/plugin.dart';
import '../../core/platform_info.dart';
import '../components/app_dialog.dart';
import '../components/app_toast.dart';
import '../components/empty_state.dart';
import '../shell/section_body.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';

class PluginsPage extends StatefulWidget {
  const PluginsPage({super.key});

  @override
  State<PluginsPage> createState() => _PluginsPageState();
}

class _PluginsPageState extends State<PluginsPage> implements SectionRefreshable {
  List<InstalledPlugin> _plugins = [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reload();
  }

  void _reload() {
    setState(() {
      _plugins = AppScope.servicesOf(context).pluginManager.plugins;
    });
  }

  @override
  void refreshSection() {
    if (!mounted) return;
    setState(() {
      _plugins = AppScope.servicesOf(context).pluginManager.plugins;
    });
  }

  Future<void> _install() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    final path = picked?.path;
    if (path == null) return;
    try {
      final manifest = await AppScope.servicesOf(
        context,
      ).pluginManager.installZip(path);
      _reload();
      if (mounted) {
        AppToast.show(
          context,
          '已安装 ${manifest.name}',
          type: AppToastType.success,
        );
      }
    } catch (error) {
      if (mounted) {
        AppToast.show(context, '安装失败：$error', type: AppToastType.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ColoredBox(
      color: palette.canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 24, 20, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '扩展与插件',
                        style: Theme.of(context).textTheme.displaySmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '用声明式清单接入 HTTP/命令工具、MCP 服务与技能',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final directory = AppScope.servicesOf(
                      context,
                    ).database.pluginsDirectory;
                    await launchUrl(Uri.file(directory.path));
                  },
                  icon: const Icon(Icons.folder_open_rounded, size: 16),
                  label: const Text('插件目录'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _install,
                  icon: const Icon(Icons.extension_rounded, size: 17),
                  label: const Text('安装插件'),
                ),
              ],
            ),
          ),
          Expanded(
            child: _plugins.isEmpty
                ? EmptyState(
                    icon: Icons.extension_outlined,
                    title: '还没有安装插件',
                    description: '插件可以贡献 HTTP/命令工具、MCP 服务或技能。\n安装前会展示权限清单。',
                    action: FilledButton.icon(
                      onPressed: _install,
                      icon: const Icon(Icons.file_upload_outlined, size: 17),
                      label: const Text('安装 .zip 插件包'),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(28, 4, 28, 40),
                    itemCount: _plugins.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, index) => _PluginCard(
                      plugin: _plugins[index],
                      onToggle: (value) async {
                        await AppScope.servicesOf(context).pluginManager
                            .setEnabled(_plugins[index].manifest.id, value);
                        _reload();
                      },
                      onOpen: () => _showPlugin(context, _plugins[index]),
                      onUninstall: () async {
                        if (await showConfirmDialog(
                          context,
                          title: '卸载插件？',
                          message: '相关工具、MCP 进程与技能将被移除。',
                          confirmLabel: '卸载',
                          destructive: true,
                        )) {
                          await AppScope.servicesOf(context).pluginManager
                              .uninstall(_plugins[index].manifest.id);
                          _reload();
                        }
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _showPlugin(BuildContext context, InstalledPlugin plugin) async {
    final manifest = plugin.manifest;
    final permissions = manifest.permissions;
    await showAppDialog<void>(
      context: context,
      title: manifest.name,
      description: '${manifest.id} · v${manifest.version} · ${manifest.author}',
      maxWidth: 680,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            manifest.description,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 14),
          Text('贡献', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _badge(context, '${manifest.tools.length} 个工具'),
              _badge(context, '${manifest.mcpServers.length} 个 MCP 服务'),
              _badge(context, '${manifest.skills.length} 个技能'),
            ],
          ),
          const SizedBox(height: 14),
          Text('权限', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          if (permissions.isEmpty)
            Text('未声明额外权限', style: Theme.of(context).textTheme.bodySmall)
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final permission in permissions)
                  _badge(
                    context,
                    permission,
                    danger: permission == 'shell' || permission == 'files',
                  ),
              ],
            ),
          const SizedBox(height: 14),
          Text('插件清单', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: context.palette.codeBackground,
              borderRadius: BorderRadius.circular(AppTokens.radiusSM),
              border: Border.all(color: context.palette.border),
            ),
            child: SelectableText(
              const JsonEncoder.withIndent('  ').convert(manifest.toJson()),
              style: TextStyle(
                fontFamily: AppTokens.monoFamily,
                fontSize: 10.5,
                color: context.palette.textSecondary,
              ),
            ),
          ),
          const SizedBox(height: 12),
          SelectableText(
            PlatformInfo.detect().isDesktop ? plugin.rootPath : manifest.id,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: context.palette.textTertiary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _badge(BuildContext context, String label, {bool danger = false}) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: danger
            ? palette.danger.withValues(alpha: 0.08)
            : palette.surfaceSunken,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: danger
              ? palette.danger.withValues(alpha: 0.25)
              : palette.border,
        ),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: danger ? palette.danger : palette.textSecondary,
          fontSize: 10,
        ),
      ),
    );
  }
}

class _PluginCard extends StatelessWidget {
  const _PluginCard({
    required this.plugin,
    required this.onToggle,
    required this.onOpen,
    required this.onUninstall,
  });

  final InstalledPlugin plugin;
  final ValueChanged<bool> onToggle;
  final VoidCallback onOpen;
  final VoidCallback onUninstall;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final manifest = plugin.manifest;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusLG),
        border: Border.all(color: palette.border),
      ),
      child: Row(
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
              Icons.extension_rounded,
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
                    Text(
                      manifest.name,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'v${manifest.version}',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.textTertiary,
                        fontSize: 9.5,
                      ),
                    ),
                    if (plugin.error != null) ...[
                      const SizedBox(width: 8),
                      Text(
                        '异常',
                        style: TextStyle(color: palette.danger, fontSize: 10),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  manifest.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: palette.textSecondary),
                ),
                const SizedBox(height: 7),
                Wrap(
                  spacing: 6,
                  children: [
                    if (manifest.tools.isNotEmpty)
                      _tag(context, '${manifest.tools.length} 工具'),
                    if (manifest.mcpServers.isNotEmpty)
                      _tag(context, '${manifest.mcpServers.length} MCP'),
                    if (manifest.skills.isNotEmpty)
                      _tag(context, '${manifest.skills.length} 技能'),
                    if (manifest.permissions.contains('shell'))
                      _tag(context, 'shell', danger: true),
                    if (manifest.permissions.contains('files'))
                      _tag(context, 'files', danger: true),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: context.tr('详情'),
            onPressed: onOpen,
            icon: const Icon(Icons.info_outline_rounded, size: 17),
          ),
          Switch.adaptive(value: plugin.enabled, onChanged: onToggle),
          IconButton(
            tooltip: context.tr('卸载'),
            onPressed: onUninstall,
            icon: Icon(
              Icons.delete_outline_rounded,
              size: 16,
              color: palette.textTertiary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _tag(BuildContext context, String label, {bool danger = false}) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: danger
            ? palette.danger.withValues(alpha: 0.08)
            : palette.surfaceSunken,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: danger
              ? palette.danger.withValues(alpha: 0.2)
              : palette.border,
        ),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: danger ? palette.danger : palette.textTertiary,
          fontSize: 9,
        ),
      ),
    );
  }
}
