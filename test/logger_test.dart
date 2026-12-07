// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/core/logger.dart';

void main() {
  test('mirrors log entries to a file and redacts credentials', () async {
    final directory = await Directory.systemTemp.createTemp('opennote-log-');
    final logger = AppLogger();
    logger.info('bootstrap', 'backfilled entry');
    final file = await logger.attachFile(directory);
    logger.warn(
      'network',
      'request failed',
      error: Exception('token=super-secret sk-abcdefgh12345678 Bearer abc.def'),
      data: {'url': 'https://user:pass@example.com/path'},
    );
    await logger.flush();

    final text = await file.readAsString();
    expect(text, contains('backfilled entry'));
    expect(text, contains('[WARN] network'));
    expect(text, isNot(contains('super-secret')));
    expect(text, isNot(contains('abcdefgh12345678')));
    expect(text, isNot(contains('abc.def')));
    expect(text, isNot(contains('user:pass')));
    expect(text, contains('https://***@example.com/path'));
    expect(await logger.snapshot(), contains('backfilled entry'));

    await logger.dispose();
    await directory.delete(recursive: true);
  });
}
