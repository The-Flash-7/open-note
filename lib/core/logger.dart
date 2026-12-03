// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:async';
import 'dart:collection';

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
class AppLogger {
  AppLogger({this.maxEntries = 2000});

  static final AppLogger instance = AppLogger();

  final int maxEntries;
  final Queue<LogEntry> _entries = Queue();
  final StreamController<LogEntry> _controller =
      StreamController<LogEntry>.broadcast();

  Stream<LogEntry> get stream => _controller.stream;
  List<LogEntry> get entries => List.unmodifiable(_entries);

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

  Future<void> dispose() => _controller.close();
}
