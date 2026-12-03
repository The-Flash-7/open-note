// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:async';

/// A lightweight cancellation primitive shared by agent runs, tools and
/// provider streams. It intentionally does not depend on Flutter.
class CancellationToken {
  bool _cancelled = false;
  String? _reason;
  final List<void Function(String? reason)> _callbacks = [];

  bool get isCancelled => _cancelled;
  String? get reason => _reason;

  void onCancel(void Function(String? reason) callback) {
    if (_cancelled) {
      callback(_reason);
    } else {
      _callbacks.add(callback);
    }
  }

  void cancel([String? reason]) {
    if (_cancelled) return;
    _cancelled = true;
    _reason = reason;
    for (final callback in List.of(_callbacks)) {
      try {
        callback(reason);
      } catch (_) {
        // Cancellation callbacks must never break the caller.
      }
    }
    _callbacks.clear();
  }

  void throwIfCancelled() {
    if (_cancelled) {
      throw OperationCancelledException(_reason ?? 'Operation cancelled');
    }
  }

  /// Creates a child token that is cancelled when either the parent or the
  /// child is cancelled. Useful for scoping sub-agent work.
  CancellationToken child() {
    final token = CancellationToken();
    onCancel((reason) => token.cancel(reason));
    return token;
  }

  static CancellationToken withTimeout(Duration duration) {
    final token = CancellationToken();
    Timer(
      duration,
      () => token.cancel('Timed out after ${duration.inSeconds}s'),
    );
    return token;
  }
}

class OperationCancelledException implements Exception {
  OperationCancelledException(this.message);
  final String message;

  @override
  String toString() => 'OperationCancelledException: $message';
}
