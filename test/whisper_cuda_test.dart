// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:path/path.dart' as p;

import 'package:open_note/core/app_info.dart';
import 'package:open_note/domain/app_settings.dart';
import 'package:open_note/services/media/media_tool_manager.dart';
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

  test('CUDA pack can be reused from the newest previous release', () {
    const oldUrl =
        'https://github.com/The-Flash-7/open-note/releases/download/'
        'v3.3.0/OpenNote-v3.3.0-whisper-cuda-win-x64.zip';
    final releases = <Map<String, Object?>>[
      {
        'tag_name': 'v3.3.1',
        'draft': false,
        'assets': [
          {
            'name': 'OpenNote-v3.3.1-windows_x86_64_setup.exe',
            'browser_download_url':
                'https://github.com/The-Flash-7/open-note/releases/download/'
                'v3.3.1/OpenNote-v3.3.1-windows_x86_64_setup.exe',
          },
        ],
      },
      {
        'tag_name': 'v3.3.0',
        'draft': false,
        'assets': [
          {
            'name': 'OpenNote-v3.3.0-whisper-cuda-win-x64.zip',
            'browser_download_url': oldUrl,
          },
        ],
      },
    ];

    expect(WhisperCuda.findPackDownloadUrl(releases), oldUrl);
  });

  test('draft and untrusted CUDA pack links are ignored', () {
    final releases = <Map<String, Object?>>[
      {
        'tag_name': 'v3.3.2',
        'draft': true,
        'assets': [
          {
            'name': 'OpenNote-v3.3.2-whisper-cuda-win-x64.zip',
            'browser_download_url':
                'https://github.com/The-Flash-7/open-note/releases/download/'
                'v3.3.2/OpenNote-v3.3.2-whisper-cuda-win-x64.zip',
          },
        ],
      },
      {
        'tag_name': 'v3.3.1',
        'draft': false,
        'assets': [
          {
            'name': 'OpenNote-v3.3.1-whisper-cuda-win-x64.zip',
            'browser_download_url': 'https://example.test/cuda.zip',
          },
        ],
      },
    ];

    expect(WhisperCuda.findPackDownloadUrl(releases), isNull);
  });

  test('CUDA pack URLs can be built for a previous release', () {
    expect(
      WhisperCuda.packFileNameForVersion('3.3.0'),
      'OpenNote-v3.3.0-whisper-cuda-win-x64.zip',
    );
    expect(
      WhisperCuda.downloadUrlForVersion('3.3.0'),
      'https://github.com/The-Flash-7/open-note/releases/download/'
      'v3.3.0/OpenNote-v3.3.0-whisper-cuda-win-x64.zip',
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

  test('local CUDA install is rejected outside Windows', () async {
    if (Platform.isWindows) return;
    final dir = await Directory.systemTemp.createTemp('opennote_cuda_test');
    addTearDown(() => dir.delete(recursive: true));
    final manager = MediaToolManager(
      rootDirectory: dir,
      settings: () => const AppSettings(),
    );
    final archive = File(p.join(dir.path, 'cuda.zip'))
      ..writeAsBytesSync([0x50]);
    await expectLater(
      manager.installCudaPackFromFile(archive),
      throwsA(isA<StateError>()),
    );
  });
}
