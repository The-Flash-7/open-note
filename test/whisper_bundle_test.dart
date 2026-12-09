// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:open_note/services/media/whisper_bundle.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('bundled whisper runtime is complete for this platform', () async {
    if (!await WhisperBundle.isAvailable()) {
      markTestSkipped('no bundled whisper runtime in this build');
      return;
    }
    final files = await WhisperBundle.assets();
    expect(files, isNotEmpty);
    expect(await WhisperBundle.version(), isNotNull);
    final names = files.map(p.basename).toSet();
    expect(
      names,
      contains(Platform.isWindows ? 'whisper-cli.exe' : 'whisper-cli'),
    );
    if (Platform.isMacOS) {
      for (final lib in [
        'libwhisper.1.dylib',
        'libggml.1.dylib',
        'libggml-base.1.dylib',
        'libggml-cpu.1.dylib',
        'libggml-metal.1.dylib',
      ]) {
        expect(names, contains(lib));
      }
    } else if (Platform.isWindows) {
      expect(names, contains('whisper.dll'));
      expect(names, contains('ggml.dll'));
      expect(names.where((n) => n.startsWith('ggml-cpu-')), isNotEmpty);
    }
  });

  test('installing the bundle produces a runnable whisper-cli', () async {
    if (!await WhisperBundle.isAvailable()) {
      markTestSkipped('no bundled whisper runtime in this build');
      return;
    }
    final temp = await Directory.systemTemp.createTemp('whisper_bundle_test');
    addTearDown(() async {
      try {
        await temp.delete(recursive: true);
      } catch (_) {}
    });
    expect(await WhisperBundle.installInto(temp), isTrue);
    final binary = File(
      p.join(temp.path, Platform.isWindows ? 'whisper-cli.exe' : 'whisper-cli'),
    );
    expect(binary.existsSync(), isTrue);
    final result = await Process.run(binary.path, ['--version'])
        .timeout(const Duration(minutes: 2));
    expect('${result.stdout}${result.stderr}', contains('whisper.cpp version'));
  });
}
