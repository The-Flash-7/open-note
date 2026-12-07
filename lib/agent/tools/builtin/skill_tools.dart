// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/text_tools.dart';
import '../../../domain/skill.dart';
import '../tool.dart';
import '../tool_deps.dart';
import '../tool_schema.dart';

List<ToolDefinition> buildSkillTools(ToolDependencies deps) {
  return [
    ToolDefinition(
      name: 'skill_list',
      displayName: '列出技能',
      description: '列出已安装且启用的技能及其用途。任务开始前可以用它确认可用工作流。',
      category: 'skills',
      readOnly: true,
      inputSchema: ToolSchema.emptyObject(),
      handler: (context, args) async {
        final skills = deps.skills.enabled;
        if (skills.isEmpty) return ToolResult.ok(content: '当前没有启用的技能。');
        final buffer = StringBuffer('共 ${skills.length} 个技能：\n');
        for (final skill in skills) {
          final tags = skill.manifest.tags;
          final suffix = tags.isEmpty ? '' : '（标签：${tags.join('、')}）';
          buffer.writeln(
            '- ${skill.name}：${TextTools.truncate(skill.description, 180)}'
            '$suffix',
          );
        }
        return ToolResult.ok(
          content: buffer.toString().trim(),
          data: skills
              .map(
                (s) => {
                  'name': s.name,
                  'description': s.description,
                  'version': s.manifest.version,
                  'tags': s.manifest.tags,
                },
              )
              .toList(),
        );
      },
    ),
    ToolDefinition(
      name: 'skill_view',
      displayName: '查看技能',
      description: '加载一个技能的完整说明（SKILL.md 正文与资源目录）。当任务与技能摘要匹配时调用，不要凭空假设技能内容。',
      category: 'skills',
      readOnly: true,
      inputSchema: ToolSchema.object(
        {'name': ToolSchema.string('技能名称（小写短横线格式）')},
        required: ['name'],
      ),
      handler: (context, args) async {
        final name = (args['name'] ?? '').toString();
        final content = await deps.skills.view(name);
        return ToolResult.ok(
          content: content,
          data: {'name': name},
          meta: {'skill': name},
        );
      },
    ),
    ToolDefinition(
      name: 'skill_read_resource',
      displayName: '读取技能资源',
      description: '读取技能目录中的参考文档、模板或示例。先用 skill_view 查看资源列表，再按路径读取。',
      category: 'skills',
      readOnly: true,
      inputSchema: ToolSchema.object(
        {
          'name': ToolSchema.string('技能名称'),
          'path': ToolSchema.string('相对技能根目录的资源路径'),
        },
        required: ['name', 'path'],
      ),
      handler: (context, args) async {
        final name = (args['name'] ?? '').toString();
        final path = (args['path'] ?? '').toString();
        final result = await deps.skills.readResource(name, path);
        if (!result.ok) return ToolResult.error(result.error ?? '读取失败');
        return ToolResult.ok(
          content: TextTools.truncate(result.content ?? '', 12000),
          data: {'name': name, 'path': path},
        );
      },
    ),
    ToolDefinition(
      name: 'skill_create',
      displayName: '创建技能',
      description:
          '把一套可复用的工作流沉淀成技能包（SKILL.md），创建后立即出现在技能中心并自动带上「${SkillTags.agentCreated}」标签。'
          '当用户说「把这个流程记成技能」「以后都这么做」「总结成可复用的方法」时调用；'
          '正文要写成可执行的步骤与检查清单，而不是这次对话的复述。',
      category: 'skills',
      risk: ToolRisk.medium,
      inputSchema: ToolSchema.object(
        {
          'name': ToolSchema.string('技能名（小写字母/数字/短横线，<=64）'),
          'description': ToolSchema.string('一句话说明技能做什么'),
          'body': ToolSchema.string('技能正文：步骤、检查清单、输出规范'),
          'when_to_use': ToolSchema.string('适用场景'),
          'allowed_tools': ToolSchema.stringArray('建议允许的工具名'),
          'tags': ToolSchema.stringArray(
            '可选标签，用于在技能中心筛选；会与「${SkillTags.agentCreated}」一起保存',
          ),
        },
        required: ['name', 'description', 'body'],
      ),
      handler: (context, args) async {
        final name = (args['name'] ?? '').toString().trim();
        final description = (args['description'] ?? '').toString().trim();
        final body = (args['body'] ?? '').toString().trim();
        if (name.isEmpty || description.isEmpty || body.isEmpty) {
          return ToolResult.error('name / description / body 不能为空');
        }
        try {
          final tags = <String>{
            SkillTags.agentCreated,
            for (final tag
                in (args['tags'] as List?)?.cast<String>() ?? const [])
              if (tag.trim().isNotEmpty) tag.trim(),
          }.toList();
          final created = await deps.skills.create(
            name: name,
            description: description,
            body: body,
            whenToUse: args['when_to_use'] as String?,
            allowedTools:
                (args['allowed_tools'] as List?)?.cast<String>() ?? const [],
            tags: tags,
          );
          return ToolResult.ok(
            content:
                '已创建技能 ${created.name}，已加入技能中心（标签：${tags.join('、')}）。'
                '之后遇到同类任务可以直接使用它。',
            data: {'name': created.name, 'tags': tags},
          );
        } catch (error) {
          return ToolResult.error('创建技能失败：$error');
        }
      },
    ),
    ToolDefinition(
      name: 'skill_run_script',
      displayName: '运行技能脚本',
      description: '运行技能目录中的脚本（.py/.sh/.js）。高风险操作，需要用户确认；脚本在技能目录内执行。',
      category: 'skills',
      risk: ToolRisk.high,
      requiresApproval: true,
      timeout: const Duration(seconds: 120),
      inputSchema: ToolSchema.object(
        {
          'name': ToolSchema.string('技能名称'),
          'path': ToolSchema.string('脚本相对路径'),
          'args': ToolSchema.stringArray('传给脚本的参数'),
        },
        required: ['name', 'path'],
      ),
      handler: (context, args) async {
        if (!deps.appSettings.shellEnabled) {
          return ToolResult.error('脚本执行未启用。请让用户在设置中开启本地命令执行。');
        }
        final name = (args['name'] ?? '').toString();
        final skill = deps.skills.get(name);
        if (skill == null) return ToolResult.error('技能 $name 不存在');
        final relative = (args['path'] ?? '').toString();
        if (relative.contains('..') || relative.startsWith('/')) {
          return ToolResult.error('脚本路径不合法');
        }
        final file = File(p.join(skill.rootPath, relative));
        if (!p.isWithin(skill.rootPath, file.path) || !file.existsSync()) {
          return ToolResult.error('脚本不存在');
        }
        final executable = switch (p.extension(file.path).toLowerCase()) {
          '.py' => 'python3',
          '.sh' => 'bash',
          '.js' => 'node',
          _ => null,
        };
        if (executable == null) return ToolResult.error('不支持的脚本类型');
        final extraArgs = (args['args'] as List?)?.cast<String>() ?? const [];
        try {
          final result = await Process.run(
            executable,
            [file.path, ...extraArgs],
            workingDirectory: skill.rootPath,
            stdoutEncoding: const SystemEncoding(),
            stderrEncoding: const SystemEncoding(),
          ).timeout(const Duration(seconds: 100));
          final output = [
            if (result.stdout.toString().trim().isNotEmpty)
              result.stdout.toString().trim(),
            if (result.stderr.toString().trim().isNotEmpty)
              '[stderr] ${result.stderr.toString().trim()}',
          ].join('\n');
          return ToolResult.ok(
            content:
                '退出码 ${result.exitCode}\n${TextTools.truncate(output, 8000)}',
            data: {'exitCode': result.exitCode},
          );
        } catch (error) {
          return ToolResult.error('脚本执行失败：$error');
        }
      },
    ),
  ];
}
