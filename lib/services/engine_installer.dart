// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/logger.dart';

/// Copies the bundled engine into the app-support directory on first launch.
/// A PyInstaller binary in `assets/engine/` wins; otherwise the Python source
/// zip is extracted (useful for development and advanced users).
class EngineInstaller {
  EngineInstaller._();

  static Future<void> ensure(Directory supportDirectory) async {
    final destination = Directory(p.join(supportDirectory.path, 'engine'));
    final binary = File(p.join(destination.path, 'opennote-engine'));
    if (binary.existsSync()) return;

    await destination.create(recursive: true);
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
      AppLogger.instance.info('engine', 'Extracted bundled engine source');
    } catch (error) {
      AppLogger.instance.warn(
        'engine',
        'Could not extract engine',
        error: error,
      );
    }

    try {
      final binaryData = await rootBundle.load('assets/engine/opennote-engine');
      await binary.writeAsBytes(binaryData.buffer.asUint8List(), flush: true);
      if (!Platform.isWindows) {
        await Process.run('chmod', ['+x', binary.path]);
      }
      AppLogger.instance.info('engine', 'Installed bundled engine binary');
    } catch (_) {
      // Source-only bundle; PythonGateway will try the system interpreter.
    }
  }
}
