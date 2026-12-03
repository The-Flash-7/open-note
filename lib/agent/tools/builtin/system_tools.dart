// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../../core/text_tools.dart';
import '../tool.dart';
import '../tool_deps.dart';
import '../tool_schema.dart';

List<ToolDefinition> buildSystemTools(ToolDependencies deps) {
  return [
    ToolDefinition(
      name: 'current_time',
      displayName: '获取当前时间',
      description: '获取当前本地时间、时区与星期。任何涉及「今天/明天/下周」的时间计算都应先调用它。',
      category: 'system',
      readOnly: true,
      inputSchema: ToolSchema.emptyObject(),
      handler: (context, args) async {
        final now = DateTime.now();
        const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
        final text =
            '${now.year}年${now.month}月${now.day}日 '
            '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')} '
            '星期${weekdays[now.weekday - 1]} '
            '（${now.timeZoneName}）';
        return ToolResult.ok(
          content: text,
          data: {
            'iso': now.toIso8601String(),
            'epochMs': now.millisecondsSinceEpoch,
            'timezone': now.timeZoneName,
            'weekday': now.weekday,
          },
        );
      },
    ),
    ToolDefinition(
      name: 'clipboard_read',
      displayName: '读取剪贴板',
      description: '读取系统剪贴板中的文本，用于快速把用户复制的内容整理成笔记。',
      category: 'system',
      readOnly: true,
      risk: ToolRisk.medium,
      inputSchema: ToolSchema.emptyObject(),
      handler: (context, args) async {
        final data = await Clipboard.getData(Clipboard.kTextPlain);
        final text = data?.text?.trim() ?? '';
        if (text.isEmpty) return ToolResult.ok(content: '剪贴板为空。');
        return ToolResult.ok(
          content:
              '剪贴板内容（${text.length} 字符）：\n${TextTools.truncate(text, 8000)}',
          data: {'text': text},
        );
      },
    ),
    ToolDefinition(
      name: 'clipboard_write',
      displayName: '写入剪贴板',
      description: '把文本写入系统剪贴板，方便用户粘贴到其他应用。',
      category: 'system',
      risk: ToolRisk.medium,
      inputSchema: ToolSchema.object(
        {'text': ToolSchema.string('要写入的文本')},
        required: ['text'],
      ),
      handler: (context, args) async {
        final text = (args['text'] ?? '').toString();
        await Clipboard.setData(ClipboardData(text: text));
        return ToolResult.ok(content: '已写入剪贴板（${text.length} 字符）。');
      },
    ),
    ToolDefinition(
      name: 'open_url',
      displayName: '打开链接',
      description: '在系统浏览器中打开一个链接，用于让用户查看来源或登录网站。',
      category: 'system',
      risk: ToolRisk.medium,
      inputSchema: ToolSchema.object(
        {'url': ToolSchema.string('http/https 链接', format: 'uri')},
        required: ['url'],
      ),
      handler: (context, args) async {
        final url = (args['url'] ?? '').toString();
        final uri = Uri.tryParse(url);
        if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
          return ToolResult.error('链接不合法');
        }
        final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
        return ToolResult.ok(content: ok ? '已在浏览器打开：$url' : '无法打开链接：$url');
      },
    ),
    ToolDefinition(
      name: 'system_notify',
      displayName: '发送通知',
      description: '发送一条系统通知或应用内提醒。',
      category: 'system',
      inputSchema: ToolSchema.object(
        {'title': ToolSchema.string('通知标题'), 'body': ToolSchema.string('通知正文')},
        required: ['title', 'body'],
      ),
      handler: (context, args) async {
        final title = (args['title'] ?? '').toString();
        final body = (args['body'] ?? '').toString();
        await deps.system.notify(title: title, body: body);
        return ToolResult.ok(content: '已发送通知。');
      },
    ),
    ToolDefinition(
      name: 'shell_run',
      displayName: '运行命令',
      description:
          '在本地运行 shell 命令。默认关闭，必须在设置中显式启用；每次调用都需要用户批准。仅用于用户明确要求的本地自动化。',
      category: 'system',
      risk: ToolRisk.high,
      requiresApproval: true,
      timeout: const Duration(seconds: 120),
      inputSchema: ToolSchema.object(
        {
          'command': ToolSchema.string('要执行的命令'),
          'cwd': ToolSchema.string('工作目录（可选）'),
        },
        required: ['command'],
      ),
      handler: (context, args) async {
        if (!deps.appSettings.shellEnabled) {
          return ToolResult.error('本地命令执行未启用。请让用户在设置中开启。');
        }
        final command = (args['command'] ?? '').toString();
        if (command.trim().isEmpty) return ToolResult.error('命令不能为空');
        final cwd = (args['cwd'] ?? deps.workspaceDirectory.path).toString();
        if (!p.isWithin(deps.workspaceDirectory.path, cwd) &&
            !p.equals(deps.workspaceDirectory.path, cwd)) {
          return ToolResult.error('工作目录必须位于 OpenNote 数据目录内');
        }
        try {
          final result = await Process.run(
            command,
            const [],
            workingDirectory: cwd,
            runInShell: true,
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
            data: {
              'exitCode': result.exitCode,
              'output': TextTools.truncate(output, 8000),
            },
          );
        } catch (error) {
          return ToolResult.error('命令执行失败：$error');
        }
      },
    ),
    ToolDefinition(
      name: 'file_list',
      displayName: '浏览文件',
      description: '列出 OpenNote 数据目录内的文件（用于附件、导出、技能资源等）。',
      category: 'system',
      readOnly: true,
      inputSchema: ToolSchema.object({
        'path': ToolSchema.string('相对数据目录的路径，默认根目录'),
      }),
      handler: (context, args) async {
        final relative = (args['path'] ?? '').toString();
        final directory = _safePath(deps.workspaceDirectory, relative);
        if (directory == null || !directory.existsSync()) {
          return ToolResult.error('目录不存在或越界');
        }
        if (directory is! Directory) return ToolResult.error('路径不是目录');
        final entries = directory.listSync()
          ..sort((a, b) => a.path.compareTo(b.path));
        final buffer = StringBuffer('${directory.path}\n');
        for (final entry in entries.take(200)) {
          buffer.writeln(
            '- ${p.basename(entry.path)}${entry is Directory ? '/' : ''}',
          );
        }
        return ToolResult.ok(
          content: buffer.toString().trim(),
          data: entries
              .map(
                (e) => {
                  'name': p.basename(e.path),
                  'isDirectory': e is Directory,
                },
              )
              .toList(),
        );
      },
    ),
    ToolDefinition(
      name: 'file_read',
      displayName: '读取文件',
      description: '读取 OpenNote 数据目录内的文本文件（最大 64KB）。',
      category: 'system',
      readOnly: true,
      inputSchema: ToolSchema.object(
        {'path': ToolSchema.string('相对数据目录的文件路径')},
        required: ['path'],
      ),
      handler: (context, args) async {
        final file = _safePath(
          deps.workspaceDirectory,
          (args['path'] ?? '').toString(),
        );
        if (file is! File || !file.existsSync()) {
          return ToolResult.error('文件不存在或越界');
        }
        final size = await file.length();
        if (size > 64 * 1024) return ToolResult.error('文件过大（$size bytes）');
        final content = await file.readAsString();
        return ToolResult.ok(
          content: TextTools.truncate(content, 60000),
          data: {'path': file.path, 'size': size},
        );
      },
    ),
    ToolDefinition(
      name: 'file_write',
      displayName: '写入文件',
      description: '在 OpenNote 数据目录内写入文本文件（最大 256KB）。破坏性操作，需要用户确认。',
      category: 'system',
      risk: ToolRisk.high,
      requiresApproval: true,
      inputSchema: ToolSchema.object(
        {
          'path': ToolSchema.string('相对数据目录的文件路径'),
          'content': ToolSchema.string('文件内容'),
        },
        required: ['path', 'content'],
      ),
      handler: (context, args) async {
        final file = _safePath(
          deps.workspaceDirectory,
          (args['path'] ?? '').toString(),
        );
        if (file is! File) return ToolResult.error('路径不合法');
        final content = (args['content'] ?? '').toString();
        if (content.length > 256 * 1024) return ToolResult.error('内容过大');
        await file.parent.create(recursive: true);
        await file.writeAsString(content);
        return ToolResult.ok(
          content: '已写入 ${file.path}（${content.length} 字符）。',
          data: {'path': file.path},
        );
      },
    ),
  ];
}

FileSystemEntity? _safePath(Directory root, String relative) {
  final normalized = relative.replaceAll('\\', '/').trim();
  if (normalized.contains('..')) return null;
  final target = p.normalize(p.join(root.path, normalized));
  if (!p.isWithin(root.path, target) && !p.equals(root.path, target)) {
    return null;
  }
  final type = FileSystemEntity.typeSync(target);
  return switch (type) {
    FileSystemEntityType.file => File(target),
    FileSystemEntityType.directory => Directory(target),
    _ => File(target),
  };
}
