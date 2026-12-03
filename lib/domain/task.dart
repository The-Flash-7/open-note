// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../core/json.dart';

enum TaskStatus { open, done, cancelled }

enum TaskPriority { low, normal, high }

enum TaskSource { manual, agent, note, automation, external, cli }

class TaskItem {
  const TaskItem({
    required this.id,
    required this.title,
    this.detail,
    this.dueAt,
    this.remindAt,
    this.status = TaskStatus.open,
    this.priority = TaskPriority.normal,
    this.source = TaskSource.manual,
    this.linkedNoteId,
    this.externalId,
    this.externalProvider,
    this.recurrence,
    this.createdAt,
    this.updatedAt,
    this.completedAt,
    this.tags = const [],
    this.meta = const {},
  });

  final String id;
  final String title;
  final String? detail;
  final DateTime? dueAt;
  final DateTime? remindAt;
  final TaskStatus status;
  final TaskPriority priority;
  final TaskSource source;
  final String? linkedNoteId;
  final String? externalId;
  final String? externalProvider;
  final String? recurrence;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? completedAt;
  final List<String> tags;
  final Map<String, Object?> meta;

  bool get isOpen => status == TaskStatus.open;
  bool get isOverdue =>
      isOpen && dueAt != null && dueAt!.isBefore(DateTime.now());

  TaskItem copyWith({
    String? title,
    Object? detail = _unset,
    Object? dueAt = _unset,
    Object? remindAt = _unset,
    TaskStatus? status,
    TaskPriority? priority,
    TaskSource? source,
    Object? linkedNoteId = _unset,
    Object? externalId = _unset,
    Object? externalProvider = _unset,
    Object? recurrence = _unset,
    DateTime? updatedAt,
    Object? completedAt = _unset,
    List<String>? tags,
    Map<String, Object?>? meta,
  }) {
    return TaskItem(
      id: id,
      title: title ?? this.title,
      detail: detail == _unset ? this.detail : detail as String?,
      dueAt: dueAt == _unset ? this.dueAt : dueAt as DateTime?,
      remindAt: remindAt == _unset ? this.remindAt : remindAt as DateTime?,
      status: status ?? this.status,
      priority: priority ?? this.priority,
      source: source ?? this.source,
      linkedNoteId: linkedNoteId == _unset
          ? this.linkedNoteId
          : linkedNoteId as String?,
      externalId: externalId == _unset
          ? this.externalId
          : externalId as String?,
      externalProvider: externalProvider == _unset
          ? this.externalProvider
          : externalProvider as String?,
      recurrence: recurrence == _unset
          ? this.recurrence
          : recurrence as String?,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      completedAt: completedAt == _unset
          ? this.completedAt
          : completedAt as DateTime?,
      tags: tags ?? this.tags,
      meta: meta ?? this.meta,
    );
  }

  Map<String, Object?> toMap() => {
    'id': id,
    'title': title,
    'detail': detail,
    'due_at': dueAt?.millisecondsSinceEpoch,
    'remind_at': remindAt?.millisecondsSinceEpoch,
    'status': status.name,
    'priority': priority.name,
    'source': source.name,
    'linked_note_id': linkedNoteId,
    'external_id': externalId,
    'external_provider': externalProvider,
    'recurrence': recurrence,
    'created_at': createdAt?.millisecondsSinceEpoch,
    'updated_at': updatedAt?.millisecondsSinceEpoch,
    'completed_at': completedAt?.millisecondsSinceEpoch,
    'tags': Json.encode(tags),
    'meta': Json.encode(meta),
  };

  factory TaskItem.fromMap(Map<String, Object?> map) => TaskItem(
    id: (map['id'] ?? '').toString(),
    title: (map['title'] ?? '').toString(),
    detail: map['detail'] as String?,
    dueAt: _date(map['due_at']),
    remindAt: _date(map['remind_at']),
    status: TaskStatus.values.firstWhere(
      (s) => s.name == map['status'],
      orElse: () => TaskStatus.open,
    ),
    priority: TaskPriority.values.firstWhere(
      (p) => p.name == map['priority'],
      orElse: () => TaskPriority.normal,
    ),
    source: TaskSource.values.firstWhere(
      (s) => s.name == map['source'],
      orElse: () => TaskSource.manual,
    ),
    linkedNoteId: map['linked_note_id'] as String?,
    externalId: map['external_id'] as String?,
    externalProvider: map['external_provider'] as String?,
    recurrence: map['recurrence'] as String?,
    createdAt: _date(map['created_at']),
    updatedAt: _date(map['updated_at']),
    completedAt: _date(map['completed_at']),
    tags: Json.decodeList(map['tags'] as String?).cast<String>(),
    meta: Json.decodeMap(map['meta'] as String?),
  );

  static DateTime? _date(Object? value) {
    final millis = Json.asInt(value);
    return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
  }
}

const _unset = Object();
