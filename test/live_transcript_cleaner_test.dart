// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/services/desktop/live_transcript_cleaner.dart';

void main() {
  test('keeps every spoken sentence and drops partial duplicates', () {
    const raw = '''
第一句今天我在测试open not的实时转入功能
二
第二句前面说的
第二句前面说过的话应该完整保存下来
第三句
最后成的笔记
最后生成的笔记不不能
最后生成的笔记里不能只剩最后一句话
完了
念完完了
念完了
完了
''';
    expect(cleanLiveTranscript(raw), '''
第一句今天我在测试open not的实时转入功能
第二句前面说过的话应该完整保存下来
最后生成的笔记里不能只剩最后一句话
念完了''');
  });

  test('a single cumulative transcript is left alone', () {
    expect(cleanLiveTranscript('第一句话是测试。\n第二句话是确认。'), '第一句话是测试。\n第二句话是确认。');
  });
}
