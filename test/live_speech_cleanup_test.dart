// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/services/desktop/live_speech_controller.dart';

void main() {
  test(
    'cleanup removes empty and stale transcripts but keeps recent ones',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'opennote-live-cleanup',
      );
      final directory = Directory('${root.path}/live_speech');
      await directory.create(recursive: true);
      final old = File('${directory.path}/live-old.txt')
        ..writeAsStringSync('old transcript');
      old.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 8)));
      final empty = File('${directory.path}/live-empty.txt')
        ..writeAsStringSync('');
      final recent = File('${directory.path}/live-recent.txt')
        ..writeAsStringSync('recent transcript');
      final unrelated = File('${directory.path}/notes.txt')
        ..writeAsStringSync('keep');

      await LiveSpeechController.cleanupStaleFiles(root);

      expect(old.existsSync(), isFalse);
      expect(empty.existsSync(), isFalse);
      expect(recent.existsSync(), isTrue);
      expect(unrelated.existsSync(), isTrue);

      await root.delete(recursive: true);
    },
  );

  test('cleanup keeps at most thirty recent non-empty transcripts', () async {
    final root = await Directory.systemTemp.createTemp('opennote-live-limit');
    final directory = Directory('${root.path}/live_speech');
    await directory.create(recursive: true);
    final now = DateTime.now();
    for (var index = 0; index < 35; index++) {
      final file = File('${directory.path}/live-$index.txt')
        ..writeAsStringSync('transcript $index');
      file.setLastModifiedSync(now.subtract(Duration(minutes: index)));
    }

    await LiveSpeechController.cleanupStaleFiles(root);
    final remaining = directory
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.txt'))
        .length;
    expect(remaining, 30);

    await root.delete(recursive: true);
  });
}
