// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:uuid/uuid.dart';

import '../core/event_bus.dart';
import '../core/text_tools.dart';
import '../data/database/task_dao.dart';
import '../domain/app_settings.dart';
import '../domain/task.dart';
import 'system_bridge.dart';

/// A task plus what happened when it was handed to the system calendar or
/// reminders app, so the UI can tell the user the truth instead of always
/// reporting success.
///
/// `created` is false when the request was folded into an existing task: the
/// agent may have created the reminder itself and the UI still offered the
/// extracted commitment, and creating it twice left two identical rows.
typedef TaskCreation = ({
  TaskItem task,
  SystemScheduleResult? schedule,
  bool created,
});

class TaskService {
  TaskService({
    required this.dao,
    required this.system,
    required this.events,
    required this.settings,
  });

  final TaskDao dao;
  final SystemBridge system;
  final EventBus events;
  final AppSettings Function() settings;
  final Uuid _uuid = const Uuid();

  Future<TaskItem> create({
    required String title,
    String? detail,
    DateTime? dueAt,
    DateTime? remindAt,
    TaskPriority priority = TaskPriority.normal,
    TaskSource source = TaskSource.manual,
    String? linkedNoteId,
    List<String> tags = const [],
    String? recurrence,
    bool scheduleSystem = true,
  }) async {
    final creation = await createTask(
      title: title,
      detail: detail,
      dueAt: dueAt,
      remindAt: remindAt,
      priority: priority,
      source: source,
      linkedNoteId: linkedNoteId,
      tags: tags,
      recurrence: recurrence,
      scheduleSystem: scheduleSystem,
    );
    return creation.task;
  }

  Future<TaskCreation> createTask({
    required String title,
    String? detail,
    DateTime? dueAt,
    DateTime? remindAt,
    TaskPriority priority = TaskPriority.normal,
    TaskSource source = TaskSource.manual,
    String? linkedNoteId,
    List<String> tags = const [],
    String? recurrence,
    bool scheduleSystem = true,
  }) async {
    final offset = settings().defaultReminderOffset;
    final effectiveRemind =
        remindAt ??
        (dueAt == null ? null : dueAt.subtract(Duration(minutes: offset)));
    var task = TaskItem(
      id: _uuid.v4(),
      title: title.trim(),
      detail: detail,
      dueAt: dueAt,
      remindAt: effectiveRemind,
      priority: priority,
      source: source,
      linkedNoteId: linkedNoteId,
      tags: tags,
      recurrence: recurrence,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

    SystemScheduleResult? scheduled;
    final provider = settings().calendarProvider;
    if (scheduleSystem &&
        settings().notificationsEnabled &&
        dueAt != null &&
        provider != 'none') {
      scheduled = await system.scheduleReminder(
        title: task.title,
        notes: task.detail,
        at: effectiveRemind ?? dueAt,
        taskId: task.id,
        preferSystemApp: provider == 'system',
      );
      task = task.copyWith(
        meta: {
          if (scheduled.externalId != null)
            'external': {
              'id': scheduled.externalId,
              'provider': scheduled.provider,
            },
          'system': _scheduleMeta(scheduled),
        },
      );
    }

    await dao.upsert(task);
    events.publish(
      DomainEvent(
        type: 'task.created',
        payload: {'taskId': task.id, 'title': task.title},
      ),
    );
    return (task: task, schedule: scheduled, created: true);
  }

  Future<TaskCreation> createFromCommitment({
    required String kind,
    required String title,
    String? detail,
    DateTime? at,
    String? sourceNoteId,
  }) async {
    // The extractor mirrors the user's instruction into `detail`
    // ("…，仅添加待办，不修改任何笔记"), which is not part of the task.
    final cleanedDetail = TextTools.cleanTaskDetail(detail);
    final existing = await _findDuplicate(title, at);
    if (existing != null) {
      return (task: existing, schedule: null, created: false);
    }
    final provider = settings().calendarProvider;
    if (kind == 'calendar' && at != null && provider != 'none') {
      final result = await system.scheduleEvent(
        title: title,
        notes: cleanedDetail,
        start: at,
        preferSystemApp: provider == 'system',
      );
      final task = TaskItem(
        id: _uuid.v4(),
        title: title,
        detail: cleanedDetail,
        dueAt: at,
        remindAt: at.subtract(
          Duration(minutes: settings().defaultReminderOffset),
        ),
        source: TaskSource.note,
        linkedNoteId: sourceNoteId,
        externalId: result.externalId,
        externalProvider: result.provider,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
        meta: {
          'kind': 'calendar',
          'systemOk': result.ok,
          'system': _scheduleMeta(result),
        },
      );
      await dao.upsert(task);
      events.publish(
        DomainEvent(
          type: 'task.created',
          payload: {'taskId': task.id, 'title': title},
        ),
      );
      return (task: task, schedule: result, created: true);
    }
    return createTask(
      title: title,
      detail: cleanedDetail,
      dueAt: at,
      source: sourceNoteId == null ? TaskSource.agent : TaskSource.note,
      linkedNoteId: sourceNoteId,
    );
  }

  Map<String, Object?> _scheduleMeta(SystemScheduleResult result) => {
    'ok': result.ok,
    'provider': result.provider,
    if (result.message != null) 'message': result.message,
    if (result.fallbackPath != null) 'path': result.fallbackPath,
  };

  /// A commitment that is already on the list, so the "add" button on a
  /// suggestion never creates a twin of what the agent just made.
  Future<TaskItem?> _findDuplicate(String title, DateTime? at) async {
    final normalised = _normaliseTitle(title);
    if (normalised.isEmpty) return null;
    final open = await dao.list(status: TaskStatus.open, limit: 200);
    for (final task in open) {
      if (_normaliseTitle(task.title) != normalised) continue;
      if (at == null || task.dueAt == null) return task;
      if (task.dueAt!.difference(at).inMinutes.abs() <= 5) return task;
    }
    return null;
  }

  static final RegExp _titleNoise = RegExp(
    r'''[\s，。、；：！？,.;:!?~·…（）()\[\]【】"'“”‘’]''',
  );

  /// Titles are compared the way a person would read them: "休息" and "休息。"
  /// are the same task.
  String _normaliseTitle(String value) =>
      value.toLowerCase().replaceAll(_titleNoise, '');

  Future<List<TaskItem>> list({TaskStatus? status, String? query}) =>
      dao.list(status: status, query: query);

  Future<void> complete(String id) async {
    await dao.complete(id);
    events.publish(
      DomainEvent(type: 'task.completed', payload: {'taskId': id}),
    );
  }

  Future<void> reopen(String id) => dao.reopen(id);

  Future<void> delete(String id) async {
    await dao.delete(id);
    events.publish(DomainEvent(type: 'task.deleted', payload: {'taskId': id}));
  }

  Future<void> reschedule(
    String id,
    DateTime? dueAt, {
    DateTime? remindAt,
  }) async {
    await dao.patch(id, {
      'due_at': dueAt?.millisecondsSinceEpoch,
      'remind_at':
          (remindAt ??
                  (dueAt == null
                      ? null
                      : dueAt.subtract(
                          Duration(minutes: settings().defaultReminderOffset),
                        )))
              ?.millisecondsSinceEpoch,
      'meta': '{}',
    });
    final task = await dao.get(id);
    if (task != null && dueAt != null) {
      await system.scheduleReminder(
        title: task.title,
        notes: task.detail,
        at: remindAt ?? task.remindAt ?? dueAt,
        taskId: task.id,
        preferSystemApp: settings().calendarProvider == 'system',
      );
    }
  }

  Future<List<TaskItem>> dueNow() => dao.dueReminders(DateTime.now());

  Future<int> openCount() => dao.countOpen();
  Future<int> todayCount() => dao.countToday();
}
