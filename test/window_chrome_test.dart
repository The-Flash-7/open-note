// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:window_manager/window_manager.dart';

import 'package:open_note/ui/components/split_handle.dart';
import 'package:open_note/ui/shell/window_controls.dart';
import 'package:open_note/ui/theme/app_palette.dart';
import 'package:open_note/ui/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final calls = <MethodCall>[];
  late bool maximized;

  setUp(() {
    calls.clear();
    maximized = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), (
          call,
        ) async {
          calls.add(call);
          return switch (call.method) {
            'isMaximized' => maximized,
            'isMinimized' => false,
            _ => true,
          };
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null);
  });

  Widget host(Widget child, {Brightness brightness = Brightness.light}) {
    final theme = brightness == Brightness.light
        ? AppTheme.light()
        : AppTheme.dark();
    return MaterialApp(
      theme: theme,
      home: Scaffold(
        body: Center(child: SizedBox(height: 200, child: child)),
      ),
    );
  }

  Future<void> hover(
    WidgetTester tester,
    Offset location, {
    bool enter = true,
  }) async {
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: enter ? Offset.zero : location);
    await tester.pump();
    await gesture.moveTo(location);
    await tester.pumpAndSettle();
  }

  testWidgets('split handle paints one hairline and thickens on hover', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        Row(
          children: [
            const Expanded(child: SizedBox()),
            SplitHandle(onDrag: (_) {}),
          ],
        ),
      ),
    );

    AnimatedContainer handle() =>
        tester.widget<AnimatedContainer>(find.byType(AnimatedContainer));

    expect(handle().constraints!.minWidth, 1);
    expect(
      (handle().decoration! as BoxDecoration).color,
      AppPalette.light.border,
    );

    await hover(tester, tester.getCenter(find.byType(SplitHandle)));

    expect(handle().constraints!.minWidth, 2);
    expect(
      (handle().decoration! as BoxDecoration).color,
      AppPalette.light.brand,
    );
  });

  testWidgets('split handle reports drag direction, inverted on the right', (
    tester,
  ) async {
    final deltas = <double>[];
    await tester.pumpWidget(
      host(
        Row(
          children: [
            const Expanded(child: SizedBox()),
            SplitHandle(onDrag: deltas.add, invert: true),
          ],
        ),
      ),
    );

    await tester.drag(find.byType(SplitHandle), const Offset(12, 0));
    await tester.pumpAndSettle();

    expect(deltas, isNotEmpty);
    expect(deltas.every((delta) => delta <= 0), isTrue);
    expect(deltas.reduce((a, b) => a + b), closeTo(-12, 0.01));
  });

  testWidgets('window controls drive the frame through window_manager', (
    tester,
  ) async {
    await tester.pumpWidget(host(const WindowControls(height: 40)));
    await tester.pumpAndSettle();

    expect(find.byType(WindowCaptionButton), findsNWidgets(3));

    calls.clear();
    await tester.tap(find.byType(WindowCaptionButton).at(0));
    await tester.pumpAndSettle();
    expect(
      calls.map((call) => call.method),
      containsAll(['isMinimized', 'minimize']),
    );

    calls.clear();
    await tester.tap(find.byType(WindowCaptionButton).at(1));
    await tester.pumpAndSettle();
    expect(
      calls.map((call) => call.method),
      containsAll(['isMaximized', 'maximize']),
    );

    calls.clear();
    await tester.tap(find.byType(WindowCaptionButton).at(2));
    await tester.pumpAndSettle();
    expect(calls.map((call) => call.method), contains('close'));
  });

  testWidgets('maximise button turns into restore after a maximise event', (
    tester,
  ) async {
    await tester.pumpWidget(host(const WindowControls(height: 40)));
    await tester.pumpAndSettle();

    bool hasIcon(String name) => tester
        .widgetList<WindowCaptionButton>(find.byType(WindowCaptionButton))
        .any((button) => button.iconName == name);

    expect(hasIcon('icon_chrome_maximize'), isTrue);

    maximized = true;
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'window_manager',
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('onEvent', {'eventName': 'maximize'}),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();

    expect(hasIcon('icon_chrome_unmaximize'), isTrue);
    expect(hasIcon('icon_chrome_maximize'), isFalse);
  });
}
