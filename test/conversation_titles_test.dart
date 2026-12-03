// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/agent/harness/conversation_titles.dart';

void main() {
  test('fallback title collapses whitespace and truncates', () {
    expect(
      ConversationTitles.fallback(
        '把上面三座城市的出行建议整理成一张清单，分城市列出，每条建议后面附一句理由。不要省略。',
      ),
      '把上面三座城市的出行建议整理成一张…',
    );
    expect(
      ConversationTitles.fallback('  \n '),
      ConversationTitles.placeholder,
    );
  });

  test('only app generated titles count as automatic', () {
    const first = '把上面三座城市的出行建议整理成一张清单';
    final fallback = ConversationTitles.fallback(first);
    expect(
      ConversationTitles.isAutomatic(ConversationTitles.placeholder, first),
      isTrue,
    );
    expect(ConversationTitles.isAutomatic(fallback, first), isTrue);
    expect(ConversationTitles.isAutomatic('我自己的标题', first), isFalse);
  });
}
