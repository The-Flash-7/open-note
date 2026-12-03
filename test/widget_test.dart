// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/core/text_tools.dart';

void main() {
  test('token estimator is conservative and CJK aware', () {
    expect(TextTools.estimateTokens(''), 0);
    expect(TextTools.estimateTokens('你好世界'), greaterThan(0));
    expect(TextTools.estimateTokens('hello world'), greaterThan(0));
  });

  test('search text expands CJK bigrams', () {
    final text = TextTools.toSearchText('会议纪要');
    expect(text, contains('会议'));
    expect(text, contains('议纪'));
  });
}
