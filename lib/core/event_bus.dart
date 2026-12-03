// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:async';

/// Typed application event used by the event bus and the automation engine.
abstract class AppEvent {
  const AppEvent();

  String get type;
  Map<String, Object?> get payload;
  DateTime get occurredAt;
}

class DomainEvent extends AppEvent {
  DomainEvent({
    required this.type,
    this.payload = const {},
    DateTime? occurredAt,
  }) : occurredAt = occurredAt ?? DateTime.now();

  @override
  final String type;
  @override
  final Map<String, Object?> payload;
  @override
  final DateTime occurredAt;
}

typedef EventHandler = FutureOr<void> Function(AppEvent event);

/// A tiny synchronous dispatch bus with async handler isolation.
/// Handlers are awaited by [publishAsync]; [publish] schedules them in order.
class EventBus {
  final Map<String, List<EventHandler>> _handlers = {};
  final List<EventHandler> _all = [];
  bool _disposed = false;

  void on(String type, EventHandler handler) {
    _handlers.putIfAbsent(type, () => []).add(handler);
  }

  void onAny(EventHandler handler) => _all.add(handler);

  void off(String type, EventHandler handler) {
    _handlers[type]?.remove(handler);
  }

  Future<void> publishAsync(AppEvent event) async {
    if (_disposed) return;
    for (final handler in List.of(_all)) {
      await _safe(handler, event);
    }
    for (final handler in List.of(_handlers[event.type] ?? const [])) {
      await _safe(handler, event);
    }
  }

  void publish(AppEvent event) {
    unawaited(publishAsync(event));
  }

  Future<void> _safe(EventHandler handler, AppEvent event) async {
    try {
      await handler(event);
    } catch (_) {
      // Event handlers must not take down the bus.
    }
  }

  void dispose() {
    _disposed = true;
    _handlers.clear();
    _all.clear();
  }
}
