// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/agent/automation/recurrence.dart';

void main() {
  group('RecurrenceRule', () {
    test('daily next occurrence', () {
      final rule = RecurrenceRule.parse('FREQ=DAILY;BYHOUR=9;BYMINUTE=0');
      final next = rule.next(DateTime(2026, 11, 30, 10, 0));
      expect(next, DateTime(2026, 12, 1, 9, 0));
    });

    test('weekly by day', () {
      final rule = RecurrenceRule.parse(
        'FREQ=WEEKLY;BYDAY=MO;BYHOUR=8;BYMINUTE=30',
      );
      // 2026-12-01 is Tuesday.
      final next = rule.next(DateTime(2026, 12, 1, 9, 0));
      expect(next, DateTime(2026, 12, 7, 8, 30));
    });

    test('until stops recurrence', () {
      final rule = RecurrenceRule.parse(
        'FREQ=DAILY;BYHOUR=9;BYMINUTE=0;UNTIL=20261201T000000Z',
      );
      final next = rule.next(DateTime(2026, 12, 2, 0, 0));
      expect(next, isNull);
    });

    test('monthly day', () {
      final rule = RecurrenceRule.parse(
        'FREQ=MONTHLY;BYMONTHDAY=15;BYHOUR=10;BYMINUTE=0',
      );
      final next = rule.next(DateTime(2026, 11, 30, 0, 0));
      expect(next, DateTime(2026, 12, 15, 10, 0));
    });
  });
}
