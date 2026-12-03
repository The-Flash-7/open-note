// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

/// A deliberately small RFC 5545 subset used by automations. It avoids pulling
/// a full calendar library while covering the common cases: daily/weekly/
/// monthly schedules with BYDAY, BYHOUR, BYMINUTE, INTERVAL and UNTIL.
class RecurrenceRule {
  const RecurrenceRule({
    required this.frequency,
    this.interval = 1,
    this.byDay = const {},
    this.byHour = const [],
    this.byMinute = const [],
    this.byMonthDay = const [],
    this.until,
  });

  final String frequency;
  final int interval;
  final Set<int> byDay;
  final List<int> byHour;
  final List<int> byMinute;
  final List<int> byMonthDay;
  final DateTime? until;

  static RecurrenceRule parse(String rrule) {
    final upper = rrule.toUpperCase();
    String? value(String key) {
      final match = RegExp('$key=([^;]+)').firstMatch(upper);
      return match?.group(1);
    }

    final freq = value('FREQ') ?? 'DAILY';
    final interval = int.tryParse(value('INTERVAL') ?? '1') ?? 1;
    final days = <int>{};
    final rawDays = value('BYDAY');
    if (rawDays != null) {
      for (final part in rawDays.split(',')) {
        final index = const [
          'MO',
          'TU',
          'WE',
          'TH',
          'FR',
          'SA',
          'SU',
        ].indexOf(part.trim());
        if (index >= 0) days.add(index + 1);
      }
    }
    List<int> numbers(String key) {
      final raw = value(key);
      if (raw == null) return const [];
      return raw
          .split(',')
          .map((e) => int.tryParse(e.trim()))
          .whereType<int>()
          .toList();
    }

    final untilRaw = value('UNTIL');
    DateTime? until;
    if (untilRaw != null) {
      until = DateTime.tryParse(untilRaw);
      if (until == null && untilRaw.length == 8) {
        until = DateTime.tryParse(
          '${untilRaw.substring(0, 4)}-${untilRaw.substring(4, 6)}-${untilRaw.substring(6, 8)}',
        );
      }
    }

    return RecurrenceRule(
      frequency: freq,
      interval: interval.clamp(1, 365),
      byDay: days,
      byHour: numbers('BYHOUR'),
      byMinute: numbers('BYMINUTE'),
      byMonthDay: numbers('BYMONTHDAY'),
      until: until,
    );
  }

  DateTime? next(DateTime after, {DateTime? startsAt}) {
    final base = startsAt != null && startsAt.isAfter(after) ? startsAt : after;
    final hours = byHour.isEmpty ? [9] : byHour;
    final minutes = byMinute.isEmpty ? [0] : byMinute;
    final times =
        <({int hour, int minute})>[
          for (final hour in hours)
            for (final minute in minutes) (hour: hour, minute: minute),
        ]..sort(
          (a, b) => a.hour == b.hour
              ? a.minute.compareTo(b.minute)
              : a.hour.compareTo(b.hour),
        );

    DateTime? candidate;
    switch (frequency) {
      case 'WEEKLY':
        final days = byDay.isEmpty ? {base.weekday} : byDay.toSet();
        for (var offset = 0; offset <= 366 * 2; offset += interval * 7) {
          for (var day = 0; day < 7; day++) {
            final date = DateTime(
              base.year,
              base.month,
              base.day + offset + day,
            );
            if (!days.contains(date.weekday)) continue;
            for (final time in times) {
              final value = DateTime(
                date.year,
                date.month,
                date.day,
                time.hour,
                time.minute,
              );
              if (value.isAfter(after) &&
                  (candidate == null || value.isBefore(candidate))) {
                candidate = value;
              }
            }
            if (candidate != null) break;
          }
          if (candidate != null) break;
        }
        break;
      case 'MONTHLY':
        final days = byMonthDay.isEmpty ? [base.day.clamp(1, 28)] : byMonthDay;
        for (var offset = 0; offset <= 24; offset += interval) {
          final month = DateTime(base.year, base.month + offset, 1);
          for (final day in days) {
            final date = DateTime(month.year, month.month, day.clamp(1, 28));
            for (final time in times) {
              final value = DateTime(
                date.year,
                date.month,
                date.day,
                time.hour,
                time.minute,
              );
              if (value.isAfter(after) &&
                  (candidate == null || value.isBefore(candidate))) {
                candidate = value;
              }
            }
          }
          if (candidate != null) break;
        }
        break;
      default:
        for (var offset = 0; offset <= 366 * 3; offset += interval) {
          final date = DateTime(base.year, base.month, base.day + offset);
          for (final time in times) {
            final value = DateTime(
              date.year,
              date.month,
              date.day,
              time.hour,
              time.minute,
            );
            if (value.isAfter(after) &&
                (candidate == null || value.isBefore(candidate))) {
              candidate = value;
            }
          }
          if (candidate != null) break;
        }
    }

    if (candidate == null) return null;
    if (until != null && candidate.isAfter(until!)) return null;
    return candidate;
  }

  static String describe(String rrule) {
    final rule = parse(rrule);
    final hour = rule.byHour.isEmpty
        ? '09'
        : rule.byHour.first.toString().padLeft(2, '0');
    final minute = rule.byMinute.isEmpty
        ? '00'
        : rule.byMinute.first.toString().padLeft(2, '0');
    return switch (rule.frequency) {
      'WEEKLY' =>
        '每周${rule.byDay.isEmpty ? '' : ' ${rule.byDay.map(_dayLabel).join('、')}'} $hour:$minute',
      'MONTHLY' =>
        '每月 ${rule.byMonthDay.isEmpty ? '' : rule.byMonthDay.join('、')} 日 $hour:$minute',
      _ => '每天 $hour:$minute',
    };
  }

  static String _dayLabel(int weekday) =>
      const ['一', '二', '三', '四', '五', '六', '日'][weekday - 1];
}
