// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' hide Text;
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/app_scope.dart';
import '../../domain/skill.dart';
import '../components/app_dialog.dart';
import '../components/app_toast.dart';
import '../components/empty_state.dart';
import '../shell/section_body.dart';
import '../markdown/markdown_view.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';

class SkillsPage extends StatefulWidget {
  const SkillsPage({super.key});

  @override
  State<SkillsPage> createState() => _SkillsPageState();
}

class _SkillsPageState extends State<SkillsPage> implements SectionRefreshable {
  List<SkillPackage> _skills = [];
  String _query = '';
  bool _showEnabledOnly = false;
  String? _tag;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reload();
  }

  void _reload() {
    final registry = AppScope.servicesOf(context).skillRegistry;
    setState(() {
      _skills = registry.all;
    });
  }

  @override
  void refreshSection() {
    // Re-reads the registry (which the agent may have written to) in place.
    final registry = AppScope.servicesOf(context).skillRegistry;
    if (!mounted) return;
    setState(() => _skills = registry.all);
  }

  List<SkillPackage> get _filtered {
    final query = _query.trim().toLowerCase();
    return _skills.where((skill) {
      if (_showEnabledOnly && !skill.enabled) return false;
      if (_tag != null && !skill.manifest.tags.contains(_tag)) return false;
      if (query.isEmpty) return true;
      return skill.name.toLowerCase().contains(query) ||
          skill.description.toLowerCase().contains(query) ||
          skill.manifest.tags.any((tag) => tag.toLowerCase().contains(query));
    }).toList();
  }

  /// Every tag in use, ordered so the agent tag stays at the front.
  List<String> get _tags {
    final tags = <String>{};
    for (final skill in _skills) {
      tags.addAll(skill.manifest.tags);
    }
    final ordered = tags.toList()..sort((a, b) => a.compareTo(b));
    if (ordered.remove(SkillTags.agentCreated)) {
      ordered.insert(0, SkillTags.agentCreated);
    }
    return ordered;
  }

  Future<void> _import() async {
    final result = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['zip', 'skill'],
    );
    final path = result?.path;
    if (path == null) return;
    try {
      final installed = await AppScope.servicesOf(
        context,
      ).skillRegistry.installZip(path);
      _reload();
      if (mounted) {
        AppToast.show(
          context,
          '已安装技能 ${installed.name}',
          type: AppToastType.success,
        );
      }
    } catch (error) {
      if (mounted) {
        AppToast.show(context, '安装失败：$error', type: AppToastType.error);
      }
    }
  }

  Future<void> _create() async {
    final draft = await showDialog<_SkillDraft>(
      context: context,
      builder: (context) => const _SkillCreateDialog(),
    );
    if (draft == null) return;
    try {
      await AppScope.servicesOf(context).skillRegistry.create(
        name: draft.name,
        description: draft.description,
        body: draft.body,
        whenToUse: draft.whenToUse,
        tags: draft.tags,
      );
      _reload();
      if (mounted) {
        AppToast.show(context, '技能已创建', type: AppToastType.success);
      }
    } catch (error) {
      if (mounted) {
        AppToast.show(context, '创建失败：$error', type: AppToastType.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final filtered = _filtered;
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
                        '技能中心',
                        style: Theme.of(context).textTheme.displaySmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '把可复用的领域工作流交给 Cici；技能包可附带 .py/.sh/.js 脚本，运行脚本需开启本地命令执行',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _import,
                  icon: const Icon(Icons.file_download_outlined, size: 16),
                  label: const Text('导入'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _create,
                  icon: const Icon(Icons.add_rounded, size: 17),
                  label: const Text('新建技能'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Row(
              children: [
                SizedBox(
                  width: 280,
                  height: 34,
                  child: AnimatedContainer(
                    duration: AppTokens.motionFast,
                    decoration: BoxDecoration(
                      color: palette.surfaceSunken,
                      borderRadius: BorderRadius.circular(AppTokens.radiusMD),
                      border: Border.all(color: palette.border),
                    ),
                    child: TextField(
                      onChanged: (value) => setState(() => _query = value),
                      textAlignVertical: TextAlignVertical.center,
                      style: Theme.of(context).textTheme.bodySmall,
                      decoration: InputDecoration(
                        hintText: context.tr('搜索技能…'),
                        hintStyle: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: palette.textTertiary),
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          size: 16,
                          color: palette.textTertiary,
                        ),
                        prefixIconConstraints: const BoxConstraints(
                          minWidth: 34,
                          minHeight: 34,
                        ),
                        filled: false,
                        isDense: true,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: const EdgeInsets.only(
                          right: 10,
                          top: 8,
                          bottom: 8,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  height: 34,
                  child: TextButton(
                    onPressed: () =>
                        setState(() => _showEnabledOnly = !_showEnabledOnly),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 34),
                      padding: const EdgeInsets.symmetric(horizontal: 13),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      alignment: Alignment.center,
                      backgroundColor: _showEnabledOnly
                          ? palette.brand
                          : palette.surface,
                      foregroundColor: _showEnabledOnly
                          ? palette.onBrand
                          : palette.textSecondary,
                      side: BorderSide(
                        color: _showEnabledOnly
                            ? palette.brand
                            : palette.border,
                      ),
                      shape: const StadiumBorder(),
                      textStyle: Theme.of(context).textTheme.labelMedium
                          ?.copyWith(
                            height: 1,
                            fontWeight: _showEnabledOnly
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        if (_showEnabledOnly) ...[
                          const Icon(Icons.check_rounded, size: 14),
                          const SizedBox(width: 4),
                        ],
                        Text(context.tr('只看启用')),
                      ],
                    ),
                  ),
                ),
                const Spacer(),
                Text(
                  '${filtered.length} 个技能',
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
                ),
              ],
            ),
          ),
          if (_tags.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 10, 28, 0),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _TagFilter(
                      label: '全部标签',
                      selected: _tag == null,
                      onTap: () => setState(() => _tag = null),
                    ),
                    for (final tag in _tags) ...[
                      const SizedBox(width: 6),
                      _TagFilter(
                        label: tag,
                        selected: _tag == tag,
                        onTap: () =>
                            setState(() => _tag = _tag == tag ? null : tag),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          Expanded(
            child: filtered.isEmpty
                ? EmptyState(
                    icon: Icons.auto_awesome_outlined,
                    title: '还没有技能',
                    description: '导入一个技能包，或把常用流程写成技能',
                    action: FilledButton.icon(
                      onPressed: _create,
                      icon: const Icon(Icons.add_rounded, size: 17),
                      label: const Text('新建技能'),
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.fromLTRB(28, 4, 28, 40),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 380,
                          mainAxisExtent: 202,
                          crossAxisSpacing: 12,
                          mainAxisSpacing: 12,
                        ),
                    itemCount: filtered.length,
                    itemBuilder: (context, index) => _SkillCard(
                      skill: filtered[index],
                      onToggle: (value) async {
                        await AppScope.servicesOf(
                          context,
                        ).skillRegistry.toggle(filtered[index].name, value);
                        _reload();
                      },
                      onOpen: () => _showSkill(context, filtered[index]),
                      onDelete: () async {
                        if (await showConfirmDialog(
                          context,
                          title: '删除技能？',
                          message: '技能目录与资源将被删除。',
                          confirmLabel: '删除',
                          destructive: true,
                        )) {
                          await AppScope.servicesOf(
                            context,
                          ).skillRegistry.delete(filtered[index].name);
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

  Future<void> _showSkill(BuildContext context, SkillPackage skill) async {
    await showAppDialog<void>(
      context: context,
      title: skill.name,
      description: skill.description,
      maxWidth: 720,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _SourceBadge(source: skill.source),
              Text(
                'v${skill.manifest.version}',
                style: Theme.of(context).textTheme.labelSmall,
              ),
              Text(
                '${skill.resources.length} 个资源',
                style: Theme.of(context).textTheme.labelSmall,
              ),
              if (skill.enabled)
                Text(
                  '已启用',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: context.palette.success,
                  ),
                ),
              if (skill.manifest.tags.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    children: [
                      for (final tag in skill.manifest.tags)
                        _TagChip(label: tag),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          MarkdownView(data: skill.body),
          if (skill.resources.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('资源', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            for (final resource in skill.resources)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  resource.isScript
                      ? Icons.terminal_rounded
                      : resource.isText
                      ? Icons.description_outlined
                      : Icons.folder_outlined,
                  size: 16,
                ),
                title: Text(resource.path),
                subtitle: Text(
                  '${resource.byteSize} bytes${resource.isScript ? ' · 可执行脚本' : ''}',
                ),
              ),
            if (skill.resources.any((resource) => resource.isScript))
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '脚本由 Agent 在技能目录内执行，每次运行都会请求确认；请先在设置中开启本地命令执行。',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: context.palette.textTertiary,
                    height: 1.5,
                  ),
                ),
              ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: () async {
                  final directory = Directory(skill.rootPath);
                  await launchUrl(Uri.file(directory.path));
                },
                icon: const Icon(Icons.folder_open_rounded, size: 16),
                label: const Text('打开目录'),
              ),
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('关闭'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SkillCard extends StatelessWidget {
  const _SkillCard({
    required this.skill,
    required this.onToggle,
    required this.onOpen,
    required this.onDelete,
  });

  final SkillPackage skill;
  final ValueChanged<bool> onToggle;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 10, 12),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusLG),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: palette.brandSoft,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  Icons.auto_awesome_rounded,
                  size: 18,
                  color: palette.brandStrong,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      skill.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'v${skill.manifest.version} · ${skill.resources.length} 资源',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.textTertiary,
                        fontSize: 9.5,
                      ),
                    ),
                  ],
                ),
              ),
              Switch.adaptive(value: skill.enabled, onChanged: onToggle),
            ],
          ),
          if (skill.manifest.tags.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _TagChip(label: skill.manifest.tags.first),
            ),
          const SizedBox(height: 8),
          Expanded(
            child: Text(
              skill.description,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: palette.textSecondary,
                height: 1.55,
              ),
            ),
          ),
          Row(
            children: [
              _SourceBadge(source: skill.source),
              const Spacer(),
              IconButton(
                tooltip: context.tr('查看'),
                onPressed: onOpen,
                icon: const Icon(Icons.open_in_new_rounded, size: 15),
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                tooltip: context.tr('删除'),
                onPressed: onDelete,
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 15,
                  color: palette.textTertiary,
                ),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A single label on a skill card or in its detail dialog. The tag the agent
/// stamps gets the brand tint so agent-made skills stand out at a glance.
class _TagChip extends StatelessWidget {
  const _TagChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final agent = label == SkillTags.agentCreated;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: agent ? palette.brandSoft : palette.surfaceSunken,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: agent ? palette.brand.withValues(alpha: 0.28) : palette.border,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (agent) ...[
            Icon(
              Icons.auto_awesome_rounded,
              size: 9,
              color: palette.brandStrong,
            ),
            const SizedBox(width: 3),
          ],
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: agent ? palette.brandStrong : palette.textTertiary,
              fontSize: 9,
              fontWeight: agent ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _TagFilter extends StatelessWidget {
  const _TagFilter({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: AppTokens.motionFast,
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? palette.brandSoft : palette.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected
                ? palette.brand.withValues(alpha: 0.45)
                : palette.border,
          ),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: selected ? palette.brandStrong : palette.textSecondary,
            fontSize: 10,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _SourceBadge extends StatelessWidget {
  const _SourceBadge({required this.source});
  final SkillSource source;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final official = source == SkillSource.bundled;
    final label = switch (source) {
      SkillSource.bundled => '官方',
      SkillSource.user => '我的',
      SkillSource.plugin => '插件',
      SkillSource.imported => '导入',
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: official ? palette.brandSoft : palette.surfaceSunken,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: official
              ? palette.brand.withValues(alpha: 0.28)
              : palette.border,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (official) ...[
            Icon(Icons.verified_rounded, size: 10, color: palette.brandStrong),
            const SizedBox(width: 3),
          ],
          Text(
            context.tr(label),
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: official ? palette.brandStrong : palette.textTertiary,
              fontSize: 9,
              fontWeight: official ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _SkillDraft {
  const _SkillDraft({
    required this.name,
    required this.description,
    required this.body,
    this.whenToUse,
    this.tags = const [],
  });
  final String name;
  final String description;
  final String body;
  final String? whenToUse;
  final List<String> tags;
}

class _SkillCreateDialog extends StatefulWidget {
  const _SkillCreateDialog();

  @override
  State<_SkillCreateDialog> createState() => _SkillCreateDialogState();
}

class _SkillCreateDialogState extends State<_SkillCreateDialog> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _description = TextEditingController();
  final TextEditingController _when = TextEditingController();
  final TextEditingController _tags = TextEditingController();
  final TextEditingController _body = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _when.dispose();
    _tags.dispose();
    _body.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppDialog(
      title: '新建技能',
      description: '技能是一套可复用的工作流；正文只在需要时加载。',
      maxWidth: 620,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _name,
            decoration: InputDecoration(
              labelText: context.tr('技能名'),
              hintText: context.tr('例如 weekly-review（小写、短横线）'),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _description,
            decoration: InputDecoration(
              labelText: context.tr('一句话说明'),
              hintText: context.tr('这个技能解决什么问题'),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _when,
            decoration: InputDecoration(
              labelText: context.tr('适用场景（可选）'),
              hintText: context.tr('什么时候应该使用它'),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _tags,
            decoration: InputDecoration(
              labelText: context.tr('标签（可选）'),
              hintText: context.tr('用逗号分隔，例如 周报, 写作, 团队'),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _body,
            maxLines: 10,
            decoration: InputDecoration(
              labelText: context.tr('技能正文'),
              hintText: context.tr('步骤、检查清单、输出模板…'),
              alignLabelWithHint: true,
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(color: context.palette.danger, fontSize: 12),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final name = _name.text.trim();
            if (!RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$').hasMatch(name)) {
              setState(() => _error = '技能名只能包含小写字母、数字和短横线');
              return;
            }
            if (_description.text.trim().isEmpty || _body.text.trim().isEmpty) {
              setState(() => _error = '说明与正文不能为空');
              return;
            }
            Navigator.of(context).pop(
              _SkillDraft(
                name: name,
                description: _description.text.trim(),
                body: _body.text.trim(),
                whenToUse: _when.text.trim(),
                tags: _parseTags(_tags.text),
              ),
            );
          },
          child: const Text('创建'),
        ),
      ],
    );
  }

  List<String> _parseTags(String raw) {
    final tags = <String>{};
    for (final part in raw.split(RegExp(r'[,，、]'))) {
      final tag = part.trim();
      if (tag.isEmpty || tag.length > 32) continue;
      tags.add(tag);
    }
    return tags.toList();
  }
}
