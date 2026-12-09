// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:open_note/domain/app_settings.dart';
import 'package:open_note/services/media/media_tool_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('rejects an imported model with the wrong size', () async {
    final dir = await Directory.systemTemp.createTemp('opennote_model_test');
    addTearDown(() => dir.delete(recursive: true));
    final manager = MediaToolManager(
      rootDirectory: dir,
      settings: () => const AppSettings(),
    );
    final fake = File(p.join(dir.path, 'ggml-base.bin'))
      ..writeAsBytesSync(List<int>.filled(32, 0));
    await expectLater(
      manager.importModelFile(fake, 'base'),
      throwsA(isA<StateError>()),
    );
  });

  test('cancelling a model download is safe without one in flight', () {
    final dir = Directory.systemTemp.createTempSync('opennote_cancel_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final manager = MediaToolManager(
      rootDirectory: dir,
      settings: () => const AppSettings(),
    );
    expect(manager.cancelModelDownload, returnsNormally);
  });
}
