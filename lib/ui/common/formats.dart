// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:intl/intl.dart';

class Formats {
  Formats._();

  static bool get _english =>
      (Intl.defaultLocale ?? 'zh').toLowerCase().startsWith('en');

  static String relativeTime(DateTime? value, {DateTime? now}) {
    if (value == null) return '';
    final current = (now ?? DateTime.now()).toLocal();
    final local = value.toLocal();
    final diff = current.difference(local);
    if (diff.inSeconds < 60) return _english ? 'just now' : '刚刚';
    if (diff.inMinutes < 60) {
      return _english ? '${diff.inMinutes} min ago' : '${diff.inMinutes} 分钟前';
    }
    if (diff.inHours < 24) {
      final hours = diff.inHours;
      return _english
          ? '$hours ${hours == 1 ? 'hour' : 'hours'} ago'
          : '$hours 小时前';
    }

    // Compare calendar days instead of 24-hour blocks so a note from two
    // nights ago is never mislabeled as "yesterday".
    final today = DateTime(current.year, current.month, current.day);
    final updated = DateTime(local.year, local.month, local.day);
    final days = today.difference(updated).inDays;
    if (days <= 0) {
      final hours = diff.inHours;
      return _english ? '$hours hours ago' : '$hours 小时前';
    }
    if (days == 1) {
      final time = DateFormat('HH:mm').format(local);
      return _english ? 'Yesterday $time' : '昨天 $time';
    }
    if (days < 7) {
      return _english ? '$days days ago' : '$days 天前';
    }
    if (current.year == local.year) {
      return DateFormat(_english ? 'MMM d' : 'M月d日').format(local);
    }
    return DateFormat(_english ? 'MMM d, yyyy' : 'yyyy年M月d日').format(local);
  }

  static String date(DateTime? value) =>
      value == null ? '' : DateFormat('yyyy-MM-dd').format(value.toLocal());

  static String dateTime(DateTime? value) => value == null
      ? ''
      : DateFormat('yyyy-MM-dd HH:mm').format(value.toLocal());

  static String time(DateTime? value) =>
      value == null ? '' : DateFormat('HH:mm').format(value.toLocal());

  static String weekday(DateTime value) {
    const names = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    const english = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return (_english ? english : names)[value.weekday - 1];
  }

  static String dueLabel(DateTime? value) {
    if (value == null) return _english ? 'No due date' : '无截止时间';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(value.year, value.month, value.day);
    final diff = target.difference(today).inDays;
    final prefix = switch (diff) {
      0 => _english ? 'Today' : '今天',
      1 => _english ? 'Tomorrow' : '明天',
      -1 => _english ? 'Yesterday' : '昨天',
      _ => date(value),
    };
    return '$prefix ${time(value)}';
  }

  static String tokens(int value) {
    if (value >= 1000000) return '${(value / 1000000).toStringAsFixed(1)}M';
    if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}k';
    return '$value';
  }
}
