// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Windows installer uses the dedicated multi-size setup icon', () {
    final script = File('windows/installer/OpenNote.iss').readAsStringSync();
    expect(script, contains('SetupIconFile=setup_icon.ico'));
    expect(script, contains('MessagesFile: "ChineseSimplified.isl"'));
    expect(
      File('windows/installer/ChineseSimplified.isl').existsSync(),
      isTrue,
    );

    final icon = File('windows/installer/setup_icon.ico').readAsBytesSync();
    expect(icon.length, greaterThan(1024));
    expect(icon.sublist(0, 4), [0, 0, 1, 0]);
    final imageCount = icon[4] | (icon[5] << 8);
    expect(imageCount, 7);
  });
}
