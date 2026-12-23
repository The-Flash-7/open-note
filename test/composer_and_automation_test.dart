// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/agent/tools/builtin/task_tools.dart';
import 'package:open_note/core/export_location.dart';
import 'package:open_note/domain/ai_provider.dart';
import 'package:open_note/domain/app_settings.dart';
import 'package:open_note/domain/tool_call.dart';
import 'package:open_note/domain/automation.dart';
import 'package:open_note/domain/conversation.dart';
import 'package:open_note/ui/assistant/assistant_widgets.dart';
import 'package:open_note/ui/assistant/chat_controller.dart';
import 'package:open_note/ui/assistant/composer_controller.dart';
import 'package:open_note/ui/theme/app_palette.dart';
import 'package:open_note/ui/theme/app_theme.dart';

void main() {
  _exportLocationTests();
  _tooltipThemeTests();
  _runStatusBarTests();

  group('composer skill tokens', () {
    ComposerController controller() {
      return ComposerController()
        ..tokenNames = () => {'weather-brief', 'weather'};
    }

    test('finds a skill mentioned anywhere in the sentence', () {
      final tokens = controller().tokensIn('请使用 weather-brief 查询北京的天气状况');
      expect(tokens, hasLength(1));
      expect(tokens.single.name, 'weather-brief');
      expect(
        '请使用 weather-brief 查询北京的天气状况'.substring(
          tokens.single.start,
          tokens.single.end,
        ),
        'weather-brief',
      );
    });

    test('the longer name wins and CJK neighbours still count', () {
      final tokens = controller().tokensIn('明天用weather-brief查一下');
      expect(tokens, hasLength(1));
      expect(tokens.single.name, 'weather-brief');
    });

    test('does not match inside a longer word or another word boundary', () {
      final c = controller();
      expect(c.tokensIn('my-weather-brief'), isEmpty);
      expect(c.tokensIn('weather_brief'), isEmpty);
    });

    test('caret snaps out of the token in the direction it was moving', () {
      final c = controller();
      const text = '请使用 weather-brief 查询';
      c.value = const TextEditingValue(text: text);
      final token = c.tokensIn(text).single;
      final inside = token.start + 3;
      expect(c.snapCaret(inside, previous: inside - 1), token.end);
      expect(c.snapCaret(inside, previous: inside + 1), token.start);
      expect(c.snapCaret(token.start), token.start);
      expect(c.snapCaret(token.end), token.end);
    });

    ComposerController withCaret(String text, TextSelection selection) {
      final c = controller();
      c.value = TextEditingValue(text: text, selection: selection);
      return c;
    }

    test('backspace deletes the whole token and one trailing space', () {
      const text = '请使用 weather-brief 查询';
      final c = controller();
      final token = c.tokensIn(text).single;
      final caret = token.end + 1; // just after the space the menu inserts
      final seeded = withCaret(text, TextSelection.collapsed(offset: caret));
      final range = seeded.deletionRange(
        TextSelection.collapsed(offset: caret),
        backspace: true,
      );
      expect(range, isNotNull);
      expect(range!.start, token.start);
      expect(range.end, token.end + 1);
      expect(range.caret, token.start);
    });

    test('forward delete removes a token from its left edge', () {
      const text = 'weather-brief 查天气';
      final c = withCaret(text, const TextSelection.collapsed(offset: 0));
      final token = c.tokensIn(text).single;
      final range = c.deletionRange(
        TextSelection.collapsed(offset: token.start),
        backspace: false,
      );
      expect(range, isNotNull);
      expect(range!.start, token.start);
      expect(range.end, token.end + 1);
    });

    test('a selection that clips a token expands to the whole token', () {
      const text = '请使用 weather-brief 查询';
      final c = withCaret(text, const TextSelection.collapsed(offset: 0));
      final token = c.tokensIn(text).single;
      final range = c.deletionRange(
        TextSelection(baseOffset: token.start + 2, extentOffset: token.end - 2),
        backspace: true,
      );
      expect(range, isNotNull);
      expect(range!.start, token.start);
      expect(range.end, token.end);
    });
  });

  group('automation notification preference', () {
    Automation sample(AutomationNotifyMode mode) => Automation(
      id: 'a1',
      name: '导出 README',
      notification: mode,
      trigger: const ScheduleTrigger(rrule: 'FREQ=WEEKLY;BYDAY=TU'),
    );

    test('survives a round trip through the row map', () {
      final notify = sample(AutomationNotifyMode.notify);
      final restored = Automation.fromMap(notify.toMap());
      expect(restored.notification, AutomationNotifyMode.notify);
      expect(restored.toMap()['notify_mode'], 'notify');
    });

    test('defaults to silent, including rows written before the column', () {
      expect(
        sample(AutomationNotifyMode.silent).notification,
        AutomationNotifyMode.silent,
      );
      final legacy = sample(AutomationNotifyMode.notify).toMap()
        ..remove('notify_mode');
      expect(
        Automation.fromMap(legacy).notification,
        AutomationNotifyMode.silent,
      );
    });

    test('a run reports how long it took', () {
      final run = AutomationRun(
        id: 'r1',
        automationId: 'a1',
        startedAt: DateTime(2026, 12, 1, 16, 0, 0),
        finishedAt: DateTime(2026, 12, 1, 16, 0, 8),
      );
      expect(run.duration, const Duration(seconds: 8));
      final running = AutomationRun(id: 'r2', automationId: 'a1');
      expect(running.duration, isNull);
    });
  });

  group('automation row alignment', () {
    testWidgets('the running ring sits on the switch center line', (
      tester,
    ) async {
      // Mirrors the trailing controls of an automation card: running ring,
      // switch and the overflow menu. The ring used to live in a 40px box
      // while its neighbours are 48px tall, which lifted it a few pixels.
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light().copyWith(platform: TargetPlatform.macOS),
          home: Scaffold(
            body: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Expanded(child: SizedBox(height: 52)),
                const SizedBox(
                  width: 40,
                  height: 48,
                  child: Center(
                    child: SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                ),
                Switch.adaptive(value: true, onChanged: (_) {}),
                PopupMenuButton<String>(itemBuilder: (_) => const []),
              ],
            ),
          ),
        ),
      );
      final ring = tester.getCenter(find.byType(CircularProgressIndicator));
      final toggle = tester.getCenter(find.byType(Switch));
      final menu = tester.getCenter(find.byType(PopupMenuButton<String>));
      expect(ring.dy, closeTo(toggle.dy, 1.5));
      expect(ring.dy, closeTo(menu.dy, 1.5));
    });
  });

  group('run status label', () {
    LiveToolCall tool(String label, {bool running = true, String id = 't'}) =>
        LiveToolCall(
          id: id,
          name: 'notes_search',
          label: label,
          status: running ? 'running' : 'ok',
        );

    test('names the tool only while it is actually running', () {
      expect(runStatusLabelFor([tool('搜索笔记')]), '正在搜索笔记…');
      expect(runStatusLabelFor([tool('读取笔记')]), '正在读取笔记…');
      expect(runStatusLabelFor([tool('搜索笔记', running: false)]), '正在处理…');
      expect(runStatusLabelFor(const []), '正在处理…');
    });

    test('the newest running tool wins and empty labels fall back', () {
      expect(
        runStatusLabelFor([tool('搜索笔记', id: 'a'), tool('读取笔记', id: 'b')]),
        '正在读取笔记…',
      );
      expect(runStatusLabelFor([tool('  ')]), '正在处理…');
    });
  });

  group('assistant typing indicator', () {
    LiveToolCall tool({String status = 'running'}) => LiveToolCall(
      id: 't',
      name: 'notes_read',
      label: '读取笔记',
      status: status,
    );

    test('stays visible after a tool completes until answer text starts', () {
      expect(
        shouldShowTypingDots(
          streaming: true,
          streamingText: '',
          liveTools: [tool(status: 'ok')],
        ),
        isTrue,
      );
      expect(
        shouldShowTypingDots(
          streaming: true,
          streamingText: '',
          liveTools: [
            tool(status: 'ok'),
            tool(status: 'running'),
          ],
        ),
        isFalse,
      );
      expect(
        shouldShowTypingDots(
          streaming: true,
          streamingText: '正在整理笔记',
          liveTools: [tool(status: 'ok')],
        ),
        isFalse,
      );
      expect(
        shouldShowTypingDots(
          streaming: false,
          streamingText: '',
          liveTools: [tool(status: 'ok')],
        ),
        isFalse,
      );
    });
  });

  group('citation chips', () {
    testWidgets('hover card lists the passages and opens the note on click', (
      tester,
    ) async {
      Citation? opened;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: CitationRow(
              citations: const [
                Citation(noteId: 'n1', title: 'README', snippet: '第一段被引用的内容'),
                Citation(noteId: 'n1', title: 'README', snippet: '第二段被引用的内容'),
                Citation(noteId: 'n1', title: 'README', snippet: '第三段'),
                Citation(noteId: 'n2', title: '富文本笔记', snippet: '另一篇'),
              ],
              onTap: (citation) => opened = citation,
            ),
          ),
        ),
      );
      expect(find.text('README'), findsOneWidget);
      expect(find.text('富文本笔记'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.byIcon(Icons.north_east_rounded), findsNothing);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('README')));
      // Hover cards are intentionally delayed, then live in the overlay.
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.textContaining('is cited 3 times'), findsOneWidget);
      expect(find.textContaining('第一段被引用的内容'), findsOneWidget);

      // The footer is a real button now, not painted tooltip text.
      await tester.tap(find.byIcon(Icons.north_east_rounded));
      await tester.pump();
      expect(opened?.noteId, 'n1');
      expect(find.byIcon(Icons.north_east_rounded), findsNothing);

      // The chip itself is the other way in, and it must keep working.
      opened = null;
      await tester.tap(find.text('README'));
      await tester.pump();
      expect(opened?.noteId, 'n1');
    });
  });

  group('citation coverage badge', () {
    testWidgets(
      'warns about missing paragraph sources without hiding the answer',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: AssistantMessageBubble(
                  message: ChatMessage(
                    id: 'm1',
                    conversationId: 'c1',
                    role: MessageRole.assistant,
                    content: '第一段正文。\n\n第二段正文。\n\n第三段正文。\n\n第四段正文。',
                    createdAt: DateTime(2026, 12, 2, 16, 34),
                    meta: const {
                      'citationAudit': {
                        'valid': 2,
                        'invalid': 0,
                        'strong': 2,
                        'weakOnly': false,
                        'strict': true,
                        'replaced': false,
                        'allowUncited': false,
                        'paragraphs': 4,
                        'coveredParagraphs': 2,
                        'coverageLow': true,
                      },
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        expect(
          find.text('Citation check · 2/4 paragraphs sourced'),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.format_align_left_rounded), findsOneWidget);
      },
    );
  });

  group('tool card chevron', () {
    testWidgets('toggles exactly once per press', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: ToolExecutionCard(
              name: 'notes_search',
              label: '搜索笔记',
              status: 'ok',
              summary: List.filled(8, '一行比较长的工具输出').join('，'),
            ),
          ),
        ),
      );
      expect(find.byIcon(Icons.expand_more_rounded), findsOneWidget);
      // A real click is not instantaneous: press, hold past the tap deadline
      // (which is when a chevron press toggles), then release. A second toggle
      // from the card underneath would cancel this one out.
      final gesture = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.expand_more_rounded)),
      );
      await tester.pump(const Duration(milliseconds: 150));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.expand_less_rounded), findsOneWidget);
      final collapse = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.expand_less_rounded)),
      );
      await tester.pump(const Duration(milliseconds: 150));
      await collapse.up();
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.expand_more_rounded), findsOneWidget);
    });
  });

  group('context window', () {
    test('user typing wins, shorthand included', () {
      expect(ModelContextWindows.parse('1m'), 1000000);
      expect(ModelContextWindows.parse('128k'), 128000);
      expect(ModelContextWindows.parse('200_000'), 200000);
      expect(ModelContextWindows.parse(' 400,000 '), 400000);
      expect(ModelContextWindows.parse(''), isNull);
      expect(ModelContextWindows.parse('lots'), isNull);
    });

    test('a custom model name still gets a sensible window', () {
      expect(ModelContextWindows.guess('deepseek-v4.1'), 1000000);
      expect(ModelContextWindows.guess('deepseek-flash'), 1000000);
      expect(ModelContextWindows.guess('deepseek-chat'), 1000000);
      expect(ModelContextWindows.guess('gpt-5.1'), 1000000);
      expect(ModelContextWindows.guess('claude-sonnet-4-5'), 1000000);
      expect(ModelContextWindows.guess('some-local-model'), isNull);
    });

    test('the explicit setting beats the model table and the guess', () {
      const custom = AiProviderConfig(
        id: 'custom',
        name: '自定义',
        protocol: AiProtocol.openaiCompatible,
        baseUrl: 'https://example.com',
        defaultModel: 'deepseek-v4.1-flash',
        contextWindow: 64000,
      );
      expect(custom.effectiveContextWindow, 64000);
      final automatic = custom.copyWith(contextWindow: null);
      expect(automatic.effectiveContextWindow, 1000000);
      final unknown = custom.copyWith(
        contextWindow: null,
        defaultModel: 'mystery',
      );
      expect(
        unknown.effectiveContextWindow,
        AiProviderConfig.fallbackContextWindow,
      );
    });

    test('a stored legacy 128k row does not hide a bigger window', () {
      // `/models` rarely publishes a window, so older rows stored the app's
      // old default; the model name is the better evidence.
      const provider = AiProviderConfig(
        id: 'deepseek',
        name: 'DeepSeek',
        protocol: AiProtocol.openaiCompatible,
        baseUrl: 'https://api.deepseek.com/v1',
        defaultModel: 'deepseek-flash',
        models: [
          AiModelInfo(id: 'deepseek-flash', contextWindow: 128000),
          AiModelInfo(id: 'deepseek-chat', contextWindow: 128000),
        ],
      );
      expect(provider.effectiveContextWindow, 1000000);

      const declared = AiProviderConfig(
        id: 'custom',
        name: '自定义',
        protocol: AiProtocol.openaiCompatible,
        baseUrl: 'https://example.com',
        defaultModel: 'deepseek-flash',
        models: [AiModelInfo(id: 'deepseek-flash', contextWindow: 64000)],
      );
      expect(declared.effectiveContextWindow, 64000);
    });

    test('round trips the override through storage', () {
      const provider = AiProviderConfig(
        id: 'custom',
        name: '自定义',
        protocol: AiProtocol.openaiCompatible,
        baseUrl: 'https://example.com',
        defaultModel: 'm',
        contextWindow: 1000000,
      );
      final restored = AiProviderConfig.fromJson(provider.toJson());
      expect(restored.contextWindow, 1000000);
      expect(restored.effectiveContextWindow, 1000000);
    });
  });

  group('task detail cleanup', () {
    test('drops the agent note and the task id', () {
      final detail = cleanTaskDetail(
        '明天上午九点提醒提交周报（一次性，截止时间同为 09:00）。'
        '注意：文本后半段已显示该提醒被创建（任务 ID 995cc905-09d1-4e91-9e25-536586b23db9），'
        '请勿重复创建。',
      );
      expect(detail, '明天上午九点提醒提交周报（一次性，截止时间同为 09:00）。');
      expect(detail!.contains('任务 ID'), isFalse);
      expect(detail.contains('请勿重复'), isFalse);
    });

    test('drops the instruction echoed back as a detail', () {
      final detail = cleanTaskDetail('30 分钟后提醒休息，仅添加待办，不修改任何笔记。');
      expect(detail, '30 分钟后提醒休息');
      expect(cleanTaskDetail('起身放松一下，休息片刻。'), '起身放松一下，休息片刻。');
      expect(cleanTaskDetail('仅添加待办'), isNull);
      expect(cleanTaskDetail('记得喝水。只提醒我，不要修改笔记。'), '记得喝水。');
    });

    test('keeps ordinary prose, including an unrelated 注意', () {
      const text = '注意：这次会议在 3 号楼。记得带上周报。';
      expect(cleanTaskDetail(text), text);
    });

    test('returns null for an empty remainder', () {
      expect(cleanTaskDetail('注意：已创建（任务 ID 12345678）'), isNull);
      expect(cleanTaskDetail(null), isNull);
    });
  });
}

void _exportLocationTests() {
  group('export location', () {
    test('a configured folder wins, whitespace trimmed', () {
      final resolved = ExportLocation.resolve(
        '  /tmp/opennote-exports  ',
        fallback: Directory('/tmp/app-exports'),
      );
      expect(resolved.path, '/tmp/opennote-exports');
    });

    test('without a setting exports land in the system Downloads folder', () {
      final resolved = ExportLocation.resolve(
        '',
        fallback: Directory('/tmp/app-exports'),
      );
      expect(resolved.path, endsWith('Downloads'));
      final home = Platform.environment['HOME'] ?? '';
      if (home.isNotEmpty) expect(resolved.path, startsWith(home));
      expect(ExportLocation.isDefault('  '), isTrue);
      expect(ExportLocation.isDefault('/tmp/x'), isFalse);
    });

    test('the chosen folder survives storage', () {
      const settings = AppSettings(exportDirectory: '/Users/me/桌面/导出');
      final restored = AppSettings.fromJson(settings.toJson());
      expect(restored.exportDirectory, '/Users/me/桌面/导出');
      expect(restored.copyWith().exportDirectory, '/Users/me/桌面/导出');
      expect(const AppSettings().exportDirectory, '');
    });
  });
}

void _tooltipThemeTests() {
  group('tooltip contrast', () {
    test('light tooltips use a surfaced bubble instead of a black slab', () {
      final light = AppTheme.light().tooltipTheme;
      final decoration = light.decoration! as BoxDecoration;
      expect(decoration.color, AppPalette.light.surfaceElevated);
      expect(light.textStyle!.color, AppPalette.light.textPrimary);
      expect(decoration.border, isNotNull);
      expect(light.constraints!.maxWidth, lessThanOrEqualTo(360));
    });

    test('dark tooltips stay on the elevated surface', () {
      final dark = AppTheme.dark().tooltipTheme;
      final decoration = dark.decoration! as BoxDecoration;
      expect(decoration.color, AppPalette.dark.surfaceElevated);
      expect(dark.textStyle!.color, AppPalette.dark.textPrimary);
    });
  });
}

void _runStatusBarTests() {
  group('run status bar', () {
    testWidgets('shows the current step and shimmers', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: RunStatusBar(label: '正在翻笔记…')),
        ),
      );
      expect(find.text('正在翻笔记…'), findsOneWidget);
      expect(find.byType(ShaderMask), findsOneWidget);
      // A repeating controller: pumping must keep working, and the page-flip
      // mark must be painting rather than an icon stand-in.
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(CustomPaint), findsWidgets);
      // The mark really turns: the painter gets a new progress every frame
      // instead of being re-created at phase zero by the panel rebuilds.
      final first = _bookProgress(tester);
      await tester.pump(const Duration(milliseconds: 200));
      final second = _bookProgress(tester);
      expect(second, isNot(first));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  });
}

double _bookProgress(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find
        .descendant(
          of: find.byType(RunStatusBar),
          matching: find.byType(CustomPaint),
        )
        .last,
  );
  return (paint.painter as dynamic).progress as double;
}
