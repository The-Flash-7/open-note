// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:open_note/core/app_info.dart';
import 'package:open_note/services/media/whisper_cuda.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('CUDA pack name carries the app version', () {
    expect(
      WhisperCuda.packFileName,
      'OpenNote-v${AppInfo.version}-whisper-cuda-win-x64.zip',
    );
    expect(
      WhisperCuda.downloadUrl,
      endsWith('/v${AppInfo.version}/${WhisperCuda.packFileName}'),
    );
  });

  test('driver version decides whether CUDA 12 is usable', () {
    const modern = NvidiaGpu(
      name: 'NVIDIA GeForce RTX 4070',
      driverVersion: '572.16',
      memoryMb: 12282,
    );
    const legacy = NvidiaGpu(
      name: 'NVIDIA GeForce GTX 1060',
      driverVersion: '537.58',
      memoryMb: 6144,
    );
    expect(modern.supportsCuda12, isTrue);
    expect(legacy.supportsCuda12, isFalse);
    expect(modern.label, contains('572.16'));
  });

  test('GPU detection is a no-op outside Windows', () async {
    if (Platform.isWindows) return;
    expect(await WhisperCuda.detectGpu(), isNull);
  });
}
