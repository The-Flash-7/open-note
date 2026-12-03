// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/core/app_info.dart';

void main() {
  test('AppInfo stays in sync with pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(
      r'^version:\s*([^\s+]+)\+(\d+)\s*$',
      multiLine: true,
    ).firstMatch(pubspec);

    expect(match, isNotNull, reason: 'pubspec.yaml needs version: x.y.z+build');
    expect(AppInfo.version, match!.group(1));
    expect(AppInfo.build, int.parse(match.group(2)!));
    expect(AppInfo.label, 'OpenNote ${AppInfo.version}');
  });
}
