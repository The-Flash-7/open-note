// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../core/logger.dart';

/// Ships whisper.cpp with the app so macOS and Windows users never need
/// Homebrew, winget or a GitHub round-trip before the first transcription.
///
/// CI stages `assets/whisper/` per platform: `whisper-cli` plus Metal dylibs on
/// macOS, `whisper-cli.exe` plus the CPU backend DLLs on Windows. Everything
/// lives in one flat folder because both loaders resolve their libraries from
/// the executable's directory.
class WhisperBundle {
  WhisperBundle._();

  static const String assetDirectory = 'assets/whisper';
  static const String _manifestPrefix = '$assetDirectory/';

  /// Files that make up the bundled runtime for this platform.
  static Future<List<String>> assets() async {
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      return manifest
          .listAssets()
          .where((key) => key.startsWith(_manifestPrefix))
          .where((key) => !key.endsWith('.gitkeep'))
          .where((key) => !key.endsWith('LICENSE.txt'))
          .toList()
        ..sort();
    } catch (_) {
      return const [];
    }
  }

  /// Version stamped into the bundle at build time (for example `v1.9.6`).
  static Future<String?> version() async {
    try {
      final value = await rootBundle.loadString(
        '$assetDirectory/VERSION.txt',
      );
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> isAvailable() async {
    final files = await assets();
    final binary = Platform.isWindows ? 'whisper-cli.exe' : 'whisper-cli';
    return files.any((key) => p.basename(key) == binary);
  }

  /// Copies the bundled runtime into [destination] (the app-managed tool
  /// directory). Returns false when this build carries no whisper assets, so
  /// callers can fall back to the online installer.
  static Future<bool> installInto(Directory destination) async {
    final files = await assets();
    final binary = Platform.isWindows ? 'whisper-cli.exe' : 'whisper-cli';
    if (!files.any((key) => p.basename(key) == binary)) return false;

    await destination.create(recursive: true);
    for (final key in files) {
      final target = File(p.join(destination.path, p.basename(key)));
      final data = await rootBundle.load(key);
      await target.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
      if (!Platform.isWindows) {
        await Process.run('chmod', ['755', target.path]);
      }
    }
    AppLogger.instance.info(
      'whisper-install',
      'Installed bundled whisper.cpp',
      data: {'files': files.length, 'target': destination.path},
    );
    return true;
  }
}
