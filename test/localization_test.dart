// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/ui/components/app_text.dart';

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
}
