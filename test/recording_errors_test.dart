// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/services/desktop/recording_errors.dart';

void main() {
  const startFallback = '无法启动录音，请检查麦克风后重试。';

  test('explains a disconnected microphone without leaking the exception', () {
    final message = friendlyRecordingError(
      Exception(
        'PlatformException(record, Failed to start recording, '
        'Input device not found from available list., null)',
      ),
      fallback: startFallback,
    );
    expect(message, contains('没有找到可用的麦克风'));
    expect(message, contains('声音 › 输入'));
    expect(message, isNot(contains('PlatformException')));
    expect(message, isNot(contains('record')));
  });

  test('gives the exact permission path', () {
    final message = friendlyRecordingError(
      Exception('Permission denied'),
      fallback: startFallback,
    );
    expect(message, contains('隐私与安全性 › 麦克风'));
  });

  test('distinguishes a microphone held by another app', () {
    final message = friendlyRecordingError(
      Exception('Input device cannot be added to the capture session.'),
      fallback: startFallback,
    );
    expect(message, contains('被其他应用占用'));
  });

  test('falls back to the action-specific sentence for unknown errors', () {
    final message = friendlyRecordingError(
      Exception('some internal platform failure'),
      fallback: startFallback,
    );
    expect(message, startFallback);
    expect(message, isNot(contains('internal platform failure')));
  });
}
