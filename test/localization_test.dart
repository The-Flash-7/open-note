// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/ui/components/app_text.dart';
import 'package:open_note/ui/i18n/app_localizations.dart';

Widget _app(Locale locale, Widget child) {
  return Localizations(
    locale: locale,
    delegates: const [DefaultWidgetsLocalizations.delegate],
    child: Directionality(textDirection: TextDirection.ltr, child: child),
  );
}

void main() {
  testWidgets('English locale translates UI copy and counts', (tester) async {
    await tester.pumpWidget(
      _app(
        const Locale('en'),
        const Column(children: [Text('保存'), Text('24 篇笔记'), Text('今天 3 项')]),
      ),
    );

    expect(find.text('Save'), findsOneWidget);
    expect(find.text('24 notes'), findsOneWidget);
    expect(find.text('3 due today'), findsOneWidget);
  });

  testWidgets('Chinese locale keeps the source copy', (tester) async {
    await tester.pumpWidget(_app(const Locale('zh'), const Text('保存')));

    expect(find.text('保存'), findsOneWidget);
    expect(find.text('Save'), findsNothing);
  });

  test('English navigation uses the compact automation label', () {
    expect(
      AppLocalizations.translateNavigationLabelForLanguage('en', '自动化'),
      'Auto',
    );
    expect(
      AppLocalizations.translateNavigationLabelForLanguage('zh', '自动化'),
      '自动化',
    );
    // The page title, command palette and other wider surfaces keep the full
    // word; only the narrow navigation tile abbreviates it.
    expect(AppLocalizations.translateForLanguage('en', '自动化'), 'Automations');
  });

  testWidgets('Q&A mode and writable badge are translated', (tester) async {
    await tester.pumpWidget(
      _app(
        const Locale('en'),
        const Column(
          children: [
            Text('问答'),
            Text('可读写 · 工具'),
            Text('只读模式访问你的 26 篇笔记，\n先引用原文，再陪你把它讲透。'),
            Text('学习材料：实时转录 2026-12-02 23:31'),
            Text('引用核对 · 3 处来源可追溯'),
            Text('知识库 26 篇 · 本地只读'),
          ],
        ),
      ),
    );

    expect(find.text('Ask'), findsOneWidget);
    expect(find.text('Read-write · Tools'), findsOneWidget);
    expect(
      find.text(
        'Read-only access to your 26 notes,\n'
        'then I quote the source and we work through it together.',
      ),
      findsOneWidget,
    );
    expect(find.text('Study material: 实时转录 2026-12-02 23:31'), findsOneWidget);
    expect(find.text('Citation check · 3 passages traced'), findsOneWidget);
    expect(
      find.text('Knowledge base: 26 notes · local read-only'),
      findsOneWidget,
    );
  });

  testWidgets('relative time units are translated with singular forms', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const Locale('en'),
        const Column(
          children: [
            Text('16 小时前'),
            Text('1 小时前'),
            Text('1 分钟前'),
            Text('1 天前'),
          ],
        ),
      ),
    );

    expect(find.text('16 hours ago'), findsOneWidget);
    expect(find.text('1 hour ago'), findsOneWidget);
    expect(find.text('1 minute ago'), findsOneWidget);
    expect(find.text('1 day ago'), findsOneWidget);
  });

  testWidgets('announcement choices are translated', (tester) async {
    await tester.pumpWidget(
      _app(
        const Locale('en'),
        const Column(
          children: [
            Text('公告'),
            Text('知道了'),
            Text('不再提醒'),
            Text('自动检查更新'),
            Text('任务到点时发送系统通知，横幅样式可在系统设置中调整'),
          ],
        ),
      ),
    );

    expect(find.text('Announcement'), findsOneWidget);
    expect(find.text('Got it'), findsOneWidget);
    expect(find.text("Don't remind me again"), findsOneWidget);
    expect(find.text('Automatically check for updates'), findsOneWidget);
    expect(
      find.text(
        'Send a system notification when a task is due; the banner style can be changed in System Settings.',
      ),
      findsOneWidget,
    );
  });

  group('settings, imports and tray panels are covered in English', () {
    const fixed = <String, String>{
      '导入文档为笔记': 'Import documents as notes',
      '导入文档': 'Import document',
      '添加自定义服务商': 'Add custom provider',
      '开机自动启动': 'Launch at login',
      '混合检索（BM25 + 向量）': 'Hybrid search (BM25 + vectors)',
      '最多引用片段数': 'Max cited passages',
      '尚未授权系统提醒': 'System reminders not authorized',
      '默认识别语言': 'Default transcription language',
      '导出位置': 'Export location',
      '诊断日志': 'Diagnostic logs',
      '查找重复': 'Find duplicates',
      '重新检查': 'Check again',
      '把可复用的领域工作流交给 Cici；技能包可附带 .py/.sh/.js 脚本，运行脚本需开启本地命令执行':
          'Give Cici reusable domain workflows. Skill packages can include .py/.sh/.js scripts; running scripts requires local command execution.',
      '打开 OpenNote': 'Open OpenNote',
      '随手记': 'Quick capture',
      '音视频转笔记': 'Media to note',
      '录音转笔记': 'Recording to note',
      '实时转录笔记（macOS）': 'Live transcription notes (macOS)',
      '退出 OpenNote': 'Quit OpenNote',
      '实时转录仅支持 macOS': 'Live transcription is only available on macOS.',
      '停止并生成笔记': 'Stop and create note',
      '开始实时转录': 'Start live transcription',
      '检查更新会先访问 OpenNote 更新服务，不可用时回落到 GitHub；如果当前网络访问不了，可以稍后再试。这不影响笔记、Cici 和本地引擎的正常使用。':
          'Update checks try the OpenNote update service first and fall back to GitHub. If neither is reachable, try again later. Notes, Cici and local engines keep working.',
    };
    test('fixed labels', () {
      for (final entry in fixed.entries) {
        expect(
          AppLocalizations.translateForLanguage('en', entry.key),
          entry.value,
          reason: entry.key,
        );
        expect(
          AppLocalizations.translateForLanguage('zh', entry.key),
          entry.key,
        );
      }
    });

    test('dynamic settings, import and assistant messages', () {
      const cases = <String, String>{
        'deepseek-flash · 上下文 1M · 原生工具调用':
            'deepseek-flash · 1M context · native tool calling',
        '已索引 32 篇 · 483 个片段 · 483 个向量':
            'Indexed 32 notes · 483 chunks · 483 vectors',
        '累计 4.8M tokens · 112 次运行': '4.8M tokens · 112 runs total',
        '高精度 FP16 已就绪，约 609 MB。':
            'High precision FP16 is ready (about 609 MB).',
        '当前生效：均衡 INT8（约 315 MB）。已选择 高精度 FP16（约 609 MB），下载并切换后会重建向量索引。':
            'Active: Balanced INT8 (about 315 MB). Selected High precision FP16 (about 609 MB); downloading and switching will rebuild the vector index.',
        '已导入 2 篇': 'Imported 2 notes',
        '已导入 2 篇 · 1 篇失败': 'Imported 2 notes · 1 failed',
        '点击「新建笔记」或按 ⌘N 时使用。纯文本不会把输入的符号当成格式；已有笔记保持原格式。':
            'Used when you click “New note” or press ⌘N. Plain text keeps symbols literal; existing notes keep their format.',
        '已压缩 3 条历史对话（约 4.2k tokens）':
            'Compacted 3 earlier messages (about 4.2k tokens)',
        '正在压缩上下文 · 生成保真摘要 · 已用 3 秒':
            'Compacting context · Generating faithful summary · 3s elapsed',
        '已更新 2 条长期记忆': 'Updated 2 long-term memories',
        '已导出 5 条消息到 /tmp/a.zip': 'Exported 5 messages to /tmp/a.zip',
        '已添加到任务，并写入系统日历': 'Added to tasks and saved to system calendar',
        '已添加到任务，但系统提醒未写入：无权限':
            "Added to tasks, but couldn't write to system reminders: 无权限",
        '下次运行：未安排 · 已运行 3 次': 'Next run: not scheduled · ran 3 times',
        '上下文 820k / 1M（82%，估算）': 'Context 820k / 1M (82%, estimated)',
      };
      for (final entry in cases.entries) {
        expect(
          AppLocalizations.translateForLanguage('en', entry.key),
          entry.value,
          reason: entry.key,
        );
      }
    });
  });

  testWidgets('English quick-capture and import copy reaches Text widgets', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const Locale('en'),
        const Column(
          children: [
            Text('先记下来，稍后再整理。'),
            Text('支持 PDF、Word、TXT、Markdown、HTML、PPTX'),
            Text('麦克风录音'),
            Text('视频/音频链接'),
          ],
        ),
      ),
    );

    expect(find.text('Jot it down now; sort it out later.'), findsOneWidget);
    expect(
      find.text('Supports PDF, Word, TXT, Markdown, HTML, PPTX'),
      findsOneWidget,
    );
    expect(find.text('Microphone recording'), findsOneWidget);
    expect(find.text('Video/audio link'), findsOneWidget);
  });
}
