// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/app_info.dart';
import '../core/logger.dart';

/// Copies the bundled engine into the app-support directory and replaces it
/// when the app is upgraded.
///
/// The binary filename includes the app version. That makes an upgrade safe:
/// a still-running engine from the previous app version can keep its old path
/// while the new app installs its own copy. The fixed legacy filename is only
/// used as a fallback for old installations.
class EngineInstaller {
  EngineInstaller._();

  /// The versioned binary used by this app build.
  static File currentBinary(Directory supportDirectory) {
    final name = Platform.isWindows
        ? 'opennote-engine-${AppInfo.version}+${AppInfo.build}.exe'
        : 'opennote-engine-${AppInfo.version}+${AppInfo.build}';
    return File(p.join(supportDirectory.path, 'engine', name));
  }

  static Future<void> ensure(Directory supportDirectory) async {
    final destination = Directory(p.join(supportDirectory.path, 'engine'));
    final binary = currentBinary(supportDirectory);
    if (binary.existsSync()) {
      await _cleanup(destination, current: binary);
      return;
    }

    await destination.create(recursive: true);
    // Keep the small source archive as a fallback for hosts without a bundled
    // binary and for advanced users inspecting the local engine.
    try {
      final data = await rootBundle.load('assets/engine.zip');
      final archive = ZipDecoder().decodeBytes(data.buffer.asUint8List());
      for (final entry in archive) {
        if (!entry.isFile) continue;
        final relative = entry.name.replaceAll('\\', '/');
        if (relative.startsWith('/') || relative.contains('..')) continue;
        final file = File(p.join(destination.path, relative));
        if (!p.isWithin(destination.path, file.path)) continue;
        await file.parent.create(recursive: true);
        await file.writeAsBytes(entry.content as List<int>);
      }
      AppLogger.instance.info('engine', 'Extracted bundled engine archive');
    } catch (error) {
      AppLogger.instance.warn(
        'engine',
        'Could not extract engine',
        error: error,
      );
    }

    // The packaged build contains the platform binary. Write it to a new
    // versioned path so an old engine process cannot lock the replacement.
    final assetName = Platform.isWindows
        ? 'opennote-engine.exe'
        : 'opennote-engine';
    try {
      final binaryData = await rootBundle.load('assets/engine/$assetName');
      final temporary = File('${binary.path}.new');
      if (temporary.existsSync()) await temporary.delete();
      await temporary.writeAsBytes(
        binaryData.buffer.asUint8List(),
        flush: true,
      );
      if (!Platform.isWindows) {
        await Process.run('chmod', ['+x', temporary.path]);
      }
      await temporary.rename(binary.path);
      AppLogger.instance.info(
        'engine',
        'Installed bundled engine ${p.basename(binary.path)}',
      );
    } catch (error) {
      AppLogger.instance.warn(
        'engine',
        'Could not install bundled engine binary',
        error: error,
      );
    }

    if (binary.existsSync()) {
      await _cleanup(destination, current: binary);
    }
  }

  static Future<void> _cleanup(
    Directory destination, {
    required File current,
  }) async {
    final currentName = p.basename(current.path);
    final legacyName = Platform.isWindows
        ? 'opennote-engine.exe'
        : 'opennote-engine';
    try {
      for (final entity in destination.listSync()) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        final versioned =
            name.startsWith('opennote-engine-') && name != currentName;
        if (name != legacyName && !versioned) continue;
        try {
          await entity.delete();
        } catch (_) {
          // An old engine may still be shutting down. Its file can be removed
          // on a later launch.
        }
      }
    } catch (_) {
      // Engine cleanup is best-effort and must never block app startup.
    }
  }
}
