// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import '../../core/app_info.dart';

/// Optional CUDA acceleration pack for Windows.
///
/// The app always ships a CPU whisper.cpp runtime, so NVIDIA support is an
/// enhancement: users with a recent driver can download a pack that swaps in a
/// CUDA build. Everything here is best effort and never blocks transcription.
class NvidiaGpu {
  const NvidiaGpu({
    required this.name,
    required this.driverVersion,
    required this.memoryMb,
  });

  final String name;
  final String driverVersion;
  final int memoryMb;

  /// The pack is built with CUDA 12.4, which needs driver 551.61 or newer.
  bool get supportsCuda12 => _driverMajor >= 551;

  int get _driverMajor {
    final match = RegExp(r'^(\d+)').firstMatch(driverVersion);
    return int.tryParse(match?.group(1) ?? '') ?? 0;
  }

  String get label => '$name · 驱动 $driverVersion';
}

class WhisperCuda {
  WhisperCuda._();

  static const String assetVersionTag = 'whisper-cuda-win-x64';

  static String get packFileName =>
      'OpenNote-v${AppInfo.version}-$assetVersionTag.zip';

  static String get downloadUrl =>
      'https://github.com/The-Flash-7/open-note/releases/download/'
      'v${AppInfo.version}/$packFileName';

  /// Probes `nvidia-smi`, which ships with every NVIDIA display driver and is
  /// on PATH in a normal Windows install.
  static Future<NvidiaGpu?> detectGpu() async {
    if (!Platform.isWindows) return null;
    try {
      final result = await Process.run('nvidia-smi', [
        '--query-gpu=name,driver_version,memory.total',
        '--format=csv,noheader,nounits',
      ]).timeout(const Duration(seconds: 8));
      if (result.exitCode != 0) return null;
      final line = result.stdout
          .toString()
          .split('\n')
          .map((l) => l.trim())
          .firstWhere((l) => l.isNotEmpty, orElse: () => '');
      if (line.isEmpty) return null;
      final parts = line.split(',').map((e) => e.trim()).toList();
      if (parts.length < 3) return null;
      return NvidiaGpu(
        name: parts[0],
        driverVersion: parts[1],
        memoryMb: int.tryParse(parts[2]) ?? 0,
      );
    } catch (_) {
      return null;
    }
  }
}
