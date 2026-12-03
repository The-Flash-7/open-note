// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:open_note/core/security/secret_vault.dart';

void main() {
  test('secret vault encrypts at rest and survives reload', () async {
    final directory = await Directory.systemTemp.createTemp('opennote_vault_');
    try {
      final vault = SecretVault(directory);
      await vault.write('apikey.demo', 'sk-super-secret');
      final raw = await File(
        p.join(directory.path, 'secrets.vault'),
      ).readAsString();
      expect(raw, isNot(contains('sk-super-secret')));

      final reloaded = SecretVault(directory);
      expect(await reloaded.read('apikey.demo'), 'sk-super-secret');
      await reloaded.delete('apikey.demo');
      expect(await reloaded.read('apikey.demo'), isNull);
    } finally {
      await directory.delete(recursive: true);
    }
  });
}
