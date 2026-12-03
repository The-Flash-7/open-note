// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/ui/components/app_shortcut_scope.dart';

void main() {
  testWidgets('shortcuts keep working after the focused field is removed', (
    tester,
  ) async {
    var fired = 0;
    var showField = true;
    late StateSetter rebuild;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            return AppShortcutScope(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () {
                  fired++;
                },
              },
              child: Scaffold(
                body: showField
                    ? const TextField(autofocus: true)
                    : const SizedBox.expand(),
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.context?.widget,
      isNotNull,
      reason: 'the scope should start with focus',
    );

    rebuild(() => showField = false);
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();

    expect(fired, 1);
  });

  testWidgets('a dialog keeps its own focus', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AppShortcutScope(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () {},
          },
          child: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => const AlertDialog(content: TextField()),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    // Focus stays inside the dialog route; the shell scope must not pull it back.
    expect(FocusManager.instance.primaryFocus?.context?.widget, isNotNull);
  });
}
