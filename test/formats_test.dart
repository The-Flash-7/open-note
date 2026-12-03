// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:open_note/ui/common/formats.dart';

void main() {
  final now = DateTime(2026, 12, 3, 10, 25);

  setUpAll(() async {
    await initializeDateFormatting();
  });
  setUp(() => Intl.defaultLocale = 'zh_CN');
  tearDown(() => Intl.defaultLocale = null);

  group('Formats.relativeTime', () {
    test('uses minutes and hours before falling back to days', () {
      expect(
        Formats.relativeTime(
          now.subtract(const Duration(seconds: 30)),
          now: now,
        ),
        '刚刚',
      );
      expect(
        Formats.relativeTime(
          now.subtract(const Duration(minutes: 1)),
          now: now,
        ),
        '1 分钟前',
      );
      expect(
        Formats.relativeTime(now.subtract(const Duration(hours: 1)), now: now),
        '1 小时前',
      );
      expect(
        Formats.relativeTime(now.subtract(const Duration(hours: 16)), now: now),
        '16 小时前',
      );
    });

    test('does not show zero days for a note from late yesterday', () {
      final lateYesterday = DateTime(2026, 12, 2, 18, 2);
      expect(Formats.relativeTime(lateYesterday, now: now), '16 小时前');
    });

    test('uses yesterday only for the previous calendar day', () {
      expect(
        Formats.relativeTime(DateTime(2026, 12, 2, 9, 25), now: now),
        '昨天 09:25',
      );
      expect(
        Formats.relativeTime(DateTime(2026, 12, 1, 23, 25), now: now),
        '2 天前',
      );
    });

    test('switches to dates after a week', () {
      expect(
        Formats.relativeTime(DateTime(2026, 11, 27, 10, 25), now: now),
        '6 天前',
      );
      expect(
        Formats.relativeTime(DateTime(2026, 11, 26, 10, 25), now: now),
        '11月26日',
      );
      expect(
        Formats.relativeTime(DateTime(2025, 12, 26, 10, 25), now: now),
        '2025年12月26日',
      );
    });

    test('returns empty for a missing timestamp', () {
      expect(Formats.relativeTime(null, now: now), '');
    });
  });

  group('Formats.relativeTime in English', () {
    setUp(() => Intl.defaultLocale = 'en');

    test('uses singular and plural hour units', () {
      expect(
        Formats.relativeTime(now.subtract(const Duration(hours: 1)), now: now),
        '1 hour ago',
      );
      expect(
        Formats.relativeTime(now.subtract(const Duration(hours: 16)), now: now),
        '16 hours ago',
      );
    });
  });
}
