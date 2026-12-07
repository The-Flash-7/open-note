// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:path/path.dart' as p;

import 'logger.dart';

/// Window geometry that survives a restart.
class SavedWindowState {
  const SavedWindowState({required this.bounds, this.maximized = false});

  final Rect bounds;
  final bool maximized;
}

/// Stores the last normal (non-maximized) window rectangle as JSON next to the
/// notes database. Layout settings in the SQLite settings row would work too,
/// but the window has to be created before the first frame and this keeps the
/// restore path synchronous from the app's point of view: one small file.
class WindowStateStore {
  WindowStateStore(this.directory);

  final Directory directory;

  File get file => File(p.join(directory.path, 'window_state.json'));

  Future<SavedWindowState?> load() async {
    try {
      final source = await file.readAsString();
      final decoded = jsonDecode(source);
      if (decoded is! Map) return null;
      final width = (decoded['width'] as num?)?.toDouble();
      final height = (decoded['height'] as num?)?.toDouble();
      final x = (decoded['x'] as num?)?.toDouble();
      final y = (decoded['y'] as num?)?.toDouble();
      if (width == null ||
          height == null ||
          x == null ||
          y == null ||
          !width.isFinite ||
          !height.isFinite ||
          !x.isFinite ||
          !y.isFinite ||
          width <= 0 ||
          height <= 0) {
        return null;
      }
      return SavedWindowState(
        bounds: Rect.fromLTWH(x, y, width, height),
        maximized: decoded['maximized'] == true,
      );
    } catch (error) {
      // Missing, unreadable or corrupt state simply means "first run".
      AppLogger.instance.debug('window', 'No restored window state: $error');
      return null;
    }
  }

  Future<void> save({required Rect bounds, required bool maximized}) async {
    try {
      await directory.create(recursive: true);
      final payload = jsonEncode({
        'x': bounds.left,
        'y': bounds.top,
        'width': bounds.width,
        'height': bounds.height,
        'maximized': maximized,
      });
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(payload, flush: true);
      await temp.rename(file.path);
    } catch (error) {
      // Losing geometry is cosmetic; never let it break closing the window.
      AppLogger.instance.warn(
        'window',
        'Could not save window state',
        error: error,
      );
    }
  }
}
