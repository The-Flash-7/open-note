// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'logger.dart';

/// Copies the active diagnostics log to a user-visible folder so it can be
/// attached to a bug report without hunting through application support.
class DiagnosticsExporter {
  DiagnosticsExporter._();

  static Future<File> exportLog() async {
    final logger = AppLogger.instance;
    final contents = await logger.snapshot();
    final destination = await _destinationDirectory();
    final target = File(
      p.join(destination.path, 'OpenNote-diagnostics-${_stamp()}.log'),
    );
    await target.writeAsString(contents, flush: true);
    return target;
  }

  static Future<Directory> _destinationDirectory() async {
    final downloads = await getDownloadsDirectory();
    final base = downloads ?? await getApplicationDocumentsDirectory();
    final directory = Directory(p.join(base.path, 'OpenNote'));
    await directory.create(recursive: true);
    return directory;
  }

  static String _stamp() {
    final now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${now.year}${two(now.month)}${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}';
  }
}
