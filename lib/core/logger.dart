// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

enum LogLevel { trace, debug, info, warn, error }

class LogEntry {
  const LogEntry({
    required this.time,
    required this.level,
    required this.tag,
    required this.message,
    this.error,
    this.stackTrace,
    this.data,
  });

  final DateTime time;
  final LogLevel level;
  final String tag;
  final String message;
  final Object? error;
  final StackTrace? stackTrace;
  final Map<String, Object?>? data;
}

/// In-process ring-buffer logger. Agent traces are attached to runs by id so
/// the UI can show an inspectable execution log without stdout spelunking.
///
/// [attachFile] additionally mirrors every entry to a per-process log file.
/// The file sink is best-effort: a locked or unwritable log directory must
/// never break the app.
class AppLogger {
  AppLogger({this.maxEntries = 2000});

  static final AppLogger instance = AppLogger();

  static const int _maxEntryLength = 20000;
  static const int _maxStackLength = 12000;

  static final RegExp _skPattern = RegExp(r'sk-[A-Za-z0-9_-]{8,}');
  static final RegExp _bearerPattern = RegExp(
    r'Bearer\s+[A-Za-z0-9._\-]+',
    caseSensitive: false,
  );
  static final RegExp _credentialPattern = RegExp(
    r'''(api[_-]?key|access[_-]?token|refresh[_-]?token|token|secret|password)["']?\s*[:=]\s*["']?[^"'\s,}]+''',
    caseSensitive: false,
  );
  static final RegExp _urlCredentialsPattern = RegExp(
    r'(https?://)[^/\s@]+@',
    caseSensitive: false,
  );

  final int maxEntries;
  final Queue<LogEntry> _entries = Queue();
  final StreamController<LogEntry> _controller =
      StreamController<LogEntry>.broadcast();

  File? _file;
  Directory? _directory;
  IOSink? _fileSink;
  Future<void> _pendingWrite = Future<void>.value();
  int _linesSinceFlush = 0;
  bool _disposed = false;

  Stream<LogEntry> get stream => _controller.stream;
  List<LogEntry> get entries => List.unmodifiable(_entries);

  /// The current process log file, once [attachFile] has succeeded.
  String? get logFilePath => _file?.path;

  /// The directory that holds all process logs.
  Directory? get logDirectory => _directory;

  /// Starts mirroring entries to a fresh file in [directory].
  ///
  /// A separate file per process keeps the main window and the tray panel
  /// engines from interleaving their writes.
  Future<File> attachFile(
    Directory directory, {
    String prefix = 'opennote',
  }) async {
    final existing = _file;
    if (existing != null) return existing;
    if (_disposed) throw StateError('AppLogger has been disposed');

    await directory.create(recursive: true);
    final now = DateTime.now();
    final name = '$prefix-${_fileStamp(now)}-$pid.log';
    final file = File(p.join(directory.path, name));
    final sink = file.openWrite(mode: FileMode.append);

    _directory = directory;
    _file = file;
    _fileSink = sink;
    _writeRaw(
      '===== OpenNote diagnostics ${now.toIso8601String()} pid=$pid =====',
    );
    // Backfill entries logged before the file was ready (bootstrap errors).
    for (final entry in _entries) {
      _writeToFile(entry);
    }
    await flush();
    unawaited(_cleanupOldLogs(directory, prefix));
    return file;
  }

  void log(
    LogLevel level,
    String tag,
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?>? data,
  }) {
    final entry = LogEntry(
      time: DateTime.now(),
      level: level,
      tag: tag,
      message: message,
      error: error,
      stackTrace: stackTrace,
      data: data,
    );
    _entries.addLast(entry);
    while (_entries.length > maxEntries) {
      _entries.removeFirst();
    }
    if (!_controller.isClosed) _controller.add(entry);
    _writeToFile(entry);
  }

  void trace(String tag, String message, {Map<String, Object?>? data}) =>
      log(LogLevel.trace, tag, message, data: data);
  void debug(String tag, String message, {Map<String, Object?>? data}) =>
      log(LogLevel.debug, tag, message, data: data);
  void info(String tag, String message, {Map<String, Object?>? data}) =>
      log(LogLevel.info, tag, message, data: data);
  void warn(
    String tag,
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?>? data,
  }) => log(
    LogLevel.warn,
    tag,
    message,
    error: error,
    stackTrace: stackTrace,
    data: data,
  );
  void error(
    String tag,
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?>? data,
  }) => log(
    LogLevel.error,
    tag,
    message,
    error: error,
    stackTrace: stackTrace,
    data: data,
  );

  /// Waits for queued writes and flushes the file sink.
  Future<void> flush() async {
    await _pendingWrite;
    try {
      await _fileSink?.flush();
    } catch (_) {
      // A failed flush must not surface as an app error.
    }
  }

  /// Returns the complete log text, falling back to the in-memory entries when
  /// the file cannot be read (for example while another process holds it).
  Future<String> snapshot() async {
    await flush();
    final file = _file;
    if (file != null) {
      try {
        return await file.readAsString();
      } catch (_) {}
    }
    return _entries.map(_formatEntry).join('\n');
  }

  Future<void> dispose() async {
    await flush();
    _disposed = true;
    final sink = _fileSink;
    _fileSink = null;
    try {
      await sink?.close();
    } catch (_) {}
    if (!_controller.isClosed) await _controller.close();
  }

  void _writeToFile(LogEntry entry) {
    final sink = _fileSink;
    if (sink == null || _disposed) return;
    final text = _formatEntry(entry);
    _pendingWrite = _pendingWrite
        .then((_) async {
          if (_fileSink == null) return;
          sink.writeln(text);
          _linesSinceFlush++;
          // Warnings and errors must survive a crash. Debug chatter is batched.
          if (entry.level.index >= LogLevel.info.index ||
              _linesSinceFlush >= 20) {
            _linesSinceFlush = 0;
            await sink.flush();
          }
        })
        .catchError((Object _) {
          // Logging is diagnostics; never let it disturb the caller.
        });
  }

  void _writeRaw(String text) {
    final sink = _fileSink;
    if (sink == null) return;
    _pendingWrite = _pendingWrite
        .then((_) async {
          if (_fileSink == null) return;
          sink.writeln(text);
        })
        .catchError((Object _) {});
  }

  String _formatEntry(LogEntry entry) {
    final buffer = StringBuffer()
      ..write(entry.time.toIso8601String())
      ..write(' [')
      ..write(entry.level.name.toUpperCase())
      ..write('] ')
      ..write(entry.tag)
      ..write(': ')
      ..write(_redact(entry.message));
    final error = entry.error;
    if (error != null) {
      buffer.write('\n  error: ${_redact(error.toString())}');
    }
    final data = entry.data;
    if (data != null) {
      buffer.write('\n  data: ${_redact(_encodeData(data))}');
    }
    final stackTrace = entry.stackTrace;
    if (stackTrace != null) {
      buffer.write(
        '\n  stack:\n${_truncate(_redact(stackTrace.toString()), _maxStackLength)}',
      );
    }
    return _truncate(buffer.toString(), _maxEntryLength);
  }

  String _encodeData(Map<String, Object?> data) {
    try {
      return jsonEncode(data, toEncodable: (value) => value.toString());
    } catch (_) {
      return data.toString();
    }
  }

  String _redact(String text) {
    var result = text.replaceAll(_skPattern, 'sk-***');
    result = result.replaceAllMapped(_bearerPattern, (_) => 'Bearer ***');
    result = result.replaceAllMapped(
      _urlCredentialsPattern,
      (match) => '${match.group(1)}***@',
    );
    result = result.replaceAllMapped(
      _credentialPattern,
      (match) => '${match.group(1)}=***',
    );
    return result;
  }

  String _truncate(String text, int max) {
    if (text.length <= max) return text;
    return '${text.substring(0, max)}\n… [truncated ${text.length - max} chars]';
  }

  Future<void> _cleanupOldLogs(Directory directory, String prefix) async {
    try {
      final files =
          directory.listSync().whereType<File>().where((file) {
            final name = p.basename(file.path);
            return name.startsWith('$prefix-') && name.endsWith('.log');
          }).toList()..sort(
            (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
          );
      final cutoff = DateTime.now().subtract(const Duration(days: 14));
      for (var index = 0; index < files.length; index++) {
        final file = files[index];
        if (file.path == _file?.path) continue;
        final tooOld = file.lastModifiedSync().isBefore(cutoff);
        if (index >= 30 || tooOld) {
          try {
            await file.delete();
          } catch (_) {}
        }
      }
    } catch (_) {
      // Cleanup is optional.
    }
  }

  String _fileStamp(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}${two(time.month)}${two(time.day)}-'
        '${two(time.hour)}${two(time.minute)}${two(time.second)}';
  }
}
