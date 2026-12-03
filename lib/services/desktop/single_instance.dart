// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Keeps a single desktop instance alive and forwards subsequent launches to
/// the running app.
///
/// macOS usually prevents a second app instance on its own, Windows has its own
/// mechanisms and Linux desktops differ; this file lock + loopback socket works
/// the same way on all three. The lock is held for the lifetime of the primary
/// process, so a crashed instance releases it automatically.
class SingleInstanceGuard {
  SingleInstanceGuard._({
    required RandomAccessFile lock,
    required ServerSocket server,
    required File infoFile,
  }) : _lock = lock,
       _server = server,
       _infoFile = infoFile;

  static const _appId = 'net.zsdn.opennote';

  final RandomAccessFile _lock;
  final ServerSocket _server;
  final File _infoFile;
  final StreamController<String> _commands = StreamController.broadcast();

  Stream<String> get commands => _commands.stream;

  /// Returns null when another instance is already running. The caller should
  /// exit in that case; [forward] has already delivered the activation message.
  static Future<SingleInstanceGuard?> acquire() async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    final lockFile = File(p.join(directory.path, '$_appId.instance.lock'));
    final infoFile = File(p.join(directory.path, '$_appId.instance.json'));

    final lock = await lockFile.open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.exclusive);
    } on FileSystemException {
      await lock.close();
      await _forwardActivation(infoFile);
      return null;
    }

    late final ServerSocket server;
    try {
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    } catch (_) {
      await lock.unlock();
      await lock.close();
      rethrow;
    }

    final guard = SingleInstanceGuard._(
      lock: lock,
      server: server,
      infoFile: infoFile,
    );
    await infoFile.writeAsString(
      jsonEncode({'port': server.port, 'pid': pid}),
      flush: true,
    );

    server.listen((socket) async {
      try {
        await for (final line
            in socket
                .cast<List<int>>()
                .transform(utf8.decoder)
                .transform(const LineSplitter())) {
          if (line.trim().isNotEmpty) guard._commands.add(line.trim());
        }
      } catch (_) {
        // A second instance may disappear while connecting.
      } finally {
        await socket.close();
      }
    });

    return guard;
  }

  static Future<void> _forwardActivation(File infoFile) async {
    for (var attempt = 0; attempt < 24; attempt++) {
      try {
        if (await infoFile.exists()) {
          final raw = jsonDecode(await infoFile.readAsString());
          final port = (raw as Map)['port'];
          if (port is int) {
            final socket = await Socket.connect(
              InternetAddress.loopbackIPv4,
              port,
              timeout: const Duration(milliseconds: 500),
            );
            socket.writeln('show');
            await socket.flush();
            await socket.close();
            return;
          }
        }
      } catch (_) {
        // The primary may still be writing its port; retry briefly.
      }
      await Future<void>.delayed(const Duration(milliseconds: 125));
    }
  }

  Future<void> dispose() async {
    await _commands.close();
    await _server.close();
    try {
      if (await _infoFile.exists()) await _infoFile.delete();
    } catch (_) {}
    try {
      await _lock.unlock();
    } catch (_) {}
    await _lock.close();
  }
}
