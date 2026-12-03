// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_note/ui/components/assistant_dock.dart';
import 'package:open_note/ui/components/immersive_switcher.dart';

const _panelKey = Key('dock-child');
const _dockKey = Key('assistant-dock');
const _dockWidth = 427.0;
const _workspaceKey = Key('workspace-layer');
const _immersiveKey = Key('immersive-layer');

void main() {
  testWidgets('assistant dock reveals and hides its child over time', (
    tester,
  ) async {
    await tester.pumpWidget(const _DockHarness());

    expect(find.byKey(_panelKey), findsNothing);

    _DockHarnessState harness() =>
        tester.state<_DockHarnessState>(find.byType(_DockHarness));

    harness().toggle();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    expect(find.byKey(_panelKey), findsOneWidget);
    final opening = tester.getSize(find.byKey(_dockKey)).width;
    expect(opening, greaterThan(0));
    expect(opening, lessThan(_dockWidth));

    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(_dockKey)).width, _dockWidth);

    harness().toggle();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    expect(find.byKey(_panelKey), findsOneWidget);
    final closing = tester.getSize(find.byKey(_dockKey)).width;
    expect(closing, greaterThan(0));
    expect(closing, lessThan(_dockWidth));

    await tester.pumpAndSettle();
    expect(find.byKey(_panelKey), findsNothing);
    expect(tester.getSize(find.byKey(_dockKey)).width, 0);
  });

  testWidgets('assistant dock opens instantly when motion is reduced', (
    tester,
  ) async {
    await tester.pumpWidget(const _DockHarness(reduceMotion: true));

    tester.state<_DockHarnessState>(find.byType(_DockHarness)).toggle();
    await tester.pump();

    expect(find.byKey(_panelKey), findsOneWidget);
    expect(tester.getSize(find.byKey(_dockKey)).width, _dockWidth);

    tester.state<_DockHarnessState>(find.byType(_DockHarness)).toggle();
    await tester.pump();

    expect(find.byKey(_panelKey), findsNothing);
    expect(tester.getSize(find.byKey(_dockKey)).width, 0);
  });

  testWidgets(
    'immersive panel slides over the workspace and leaves it intact',
    (tester) async {
      await tester.pumpWidget(const _SwitcherHarness());

      expect(find.byKey(_workspaceKey), findsOneWidget);
      expect(find.byKey(_immersiveKey), findsNothing);

      tester
          .state<_SwitcherHarnessState>(find.byType(_SwitcherHarness))
          .toggle();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byKey(_immersiveKey), findsOneWidget);
      final entering = tester.getTopLeft(find.byKey(_immersiveKey)).dx;
      expect(entering, greaterThan(0));

      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(_immersiveKey)).dx, 0);
      expect(find.byKey(_workspaceKey), findsOneWidget);

      tester
          .state<_SwitcherHarnessState>(find.byType(_SwitcherHarness))
          .toggle();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byKey(_immersiveKey), findsOneWidget);
      expect(tester.getTopLeft(find.byKey(_immersiveKey)).dx, greaterThan(0));

      await tester.pumpAndSettle();
      expect(find.byKey(_immersiveKey), findsNothing);
      expect(find.byKey(_workspaceKey), findsOneWidget);
    },
  );

  testWidgets('immersive layer swaps immediately when motion is reduced', (
    tester,
  ) async {
    await tester.pumpWidget(const _SwitcherHarness(reduceMotion: true));

    tester.state<_SwitcherHarnessState>(find.byType(_SwitcherHarness)).toggle();
    await tester.pump();

    expect(find.byKey(_immersiveKey), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(_immersiveKey)).dx, 0);

    tester.state<_SwitcherHarnessState>(find.byType(_SwitcherHarness)).toggle();
    await tester.pump();
    await tester.pump();

    expect(find.byKey(_immersiveKey), findsNothing);
    expect(find.byKey(_workspaceKey), findsOneWidget);
  });
}

class _DockHarness extends StatefulWidget {
  const _DockHarness({this.reduceMotion = false});

  final bool reduceMotion;

  @override
  State<_DockHarness> createState() => _DockHarnessState();
}

class _DockHarnessState extends State<_DockHarness> {
  bool _open = false;

  void toggle() {
    setState(() => _open = !_open);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Expanded(
              child: ColoredBox(
                color: Color(0xFFFFFFFF),
                child: Center(child: Text('editor')),
              ),
            ),
            AssistantDock(
              key: _dockKey,
              open: _open,
              width: _dockWidth,
              reduceMotion: widget.reduceMotion,
              child: const ColoredBox(
                key: _panelKey,
                color: Color(0xFF00FF00),
                child: SizedBox(width: _dockWidth),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SwitcherHarness extends StatefulWidget {
  const _SwitcherHarness({this.reduceMotion = false});

  final bool reduceMotion;

  @override
  State<_SwitcherHarness> createState() => _SwitcherHarnessState();
}

class _SwitcherHarnessState extends State<_SwitcherHarness> {
  bool _immersive = false;

  void toggle() {
    setState(() => _immersive = !_immersive);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: ImmersiveSwitcher(
          immersive: _immersive,
          reduceMotion: widget.reduceMotion,
          duration: const Duration(milliseconds: 400),
          workspace: const ColoredBox(
            key: _workspaceKey,
            color: Color(0xFFFFFFFF),
            child: Center(child: Text('workspace')),
          ),
          immersiveChild: const ColoredBox(
            key: _immersiveKey,
            color: Color(0xFFCCFFCC),
            child: Center(child: Text('assistant')),
          ),
        ),
      ),
    );
  }
}
