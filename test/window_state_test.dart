// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/core/window_state.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('opennote-window-state');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('saved geometry is restored', () async {
    final store = WindowStateStore(temp);
    await store.save(
      bounds: const Rect.fromLTWH(120, 80, 1000, 660),
      maximized: false,
    );

    final saved = await WindowStateStore(temp).load();
    expect(saved, isNotNull);
    expect(saved!.bounds, const Rect.fromLTWH(120, 80, 1000, 660));
    expect(saved.maximized, isFalse);
    expect(File(p.join(temp.path, 'window_state.json')).existsSync(), isTrue);
  });

  test('the maximized flag survives a restart', () async {
    final store = WindowStateStore(temp);
    await store.save(
      bounds: const Rect.fromLTWH(0, 0, 1100, 720),
      maximized: true,
    );
    expect((await store.load())!.maximized, isTrue);
  });

  test('missing or corrupt state is ignored', () async {
    final store = WindowStateStore(temp);
    expect(await store.load(), isNull);

    await File(p.join(temp.path, 'window_state.json')).writeAsString('{oops');
    expect(await store.load(), isNull);
  });
}
