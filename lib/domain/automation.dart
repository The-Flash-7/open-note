// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../core/json.dart';

sealed class AutomationTrigger {
  const AutomationTrigger();

  String get type;
  Map<String, Object?> toJson();

  static AutomationTrigger fromJson(Map<String, Object?> json) {
    return switch (json['type']) {
      'schedule' => ScheduleTrigger(
        rrule: (json['rrule'] ?? '').toString(),
        timezone: (json['timezone'] ?? 'local').toString(),
        startsAt: _date(json['startsAt']),
      ),
      'event' => EventTrigger(
        eventType: (json['eventType'] ?? '').toString(),
        filters: Json.asMap(json['filters']),
      ),
      'keyword' => KeywordTrigger(
        keywords: Json.decodeList(
          json['keywords'] is String ? json['keywords'] as String : null,
        ).cast<String>(),
        source: (json['source'] ?? 'conversation').toString(),
      ),
      _ => const ManualTrigger(),
    };
  }

  static DateTime? _date(Object? value) {
    if (value == null) return null;
    final millis = Json.asInt(value);
    return millis == null
        ? DateTime.tryParse(value.toString())
        : DateTime.fromMillisecondsSinceEpoch(millis);
  }
}

class ManualTrigger extends AutomationTrigger {
  const ManualTrigger();

  @override
  String get type => 'manual';

  @override
  Map<String, Object?> toJson() => {'type': type};
}

class ScheduleTrigger extends AutomationTrigger {
  const ScheduleTrigger({
    required this.rrule,
    this.timezone = 'local',
    this.startsAt,
  });

  /// RFC 5545 subset: FREQ=DAILY/WEEKLY/MONTHLY, BYDAY, BYHOUR, BYMINUTE,
  /// INTERVAL, COUNT, UNTIL.
  final String rrule;
  final String timezone;
  final DateTime? startsAt;

  @override
  String get type => 'schedule';

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'rrule': rrule,
    'timezone': timezone,
    if (startsAt != null) 'startsAt': startsAt!.toIso8601String(),
  };
}

class EventTrigger extends AutomationTrigger {
  const EventTrigger({required this.eventType, this.filters = const {}});

  final String eventType;
  final Map<String, Object?> filters;

  @override
  String get type => 'event';

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'eventType': eventType,
    if (filters.isNotEmpty) 'filters': filters,
  };
}

class KeywordTrigger extends AutomationTrigger {
  const KeywordTrigger({required this.keywords, this.source = 'conversation'});

  final List<String> keywords;
  final String source;

  @override
  String get type => 'keyword';

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'keywords': Json.encode(keywords),
    'source': source,
  };
}

class AutomationCondition {
  const AutomationCondition({
    required this.field,
    required this.op,
    required this.value,
  });

  final String field;
  final String op;
  final Object? value;

  Map<String, Object?> toJson() => {'field': field, 'op': op, 'value': value};

  factory AutomationCondition.fromJson(Map<String, Object?> json) =>
      AutomationCondition(
        field: (json['field'] ?? '').toString(),
        op: (json['op'] ?? 'eq').toString(),
        value: json['value'],
      );

  bool evaluate(Map<String, Object?> data) {
    final actual = data[field];
    return switch (op) {
      'eq' => actual == value,
      'neq' => actual != value,
      'contains' =>
        actual?.toString().contains(value?.toString() ?? '') ?? false,
      'startsWith' =>
        actual?.toString().startsWith(value?.toString() ?? '') ?? false,
      'gt' => (Json.asDouble(actual) ?? 0) > (Json.asDouble(value) ?? 0),
      'lt' => (Json.asDouble(actual) ?? 0) < (Json.asDouble(value) ?? 0),
      _ => false,
    };
  }
}

sealed class AutomationAction {
  const AutomationAction();

  String get type;
  Map<String, Object?> toJson();

  static AutomationAction fromJson(Map<String, Object?> json) {
    return switch (json['type']) {
      'agent.run' => AgentRunAction(
        prompt: (json['prompt'] ?? '').toString(),
        agentId: json['agentId'] as String?,
        mode: (json['mode'] ?? 'agent').toString(),
      ),
      'note.create' => CreateNoteAction(
        title: (json['title'] ?? '').toString(),
        content: (json['content'] ?? '').toString(),
        categoryId: json['categoryId'] as String?,
        tags: Json.decodeList(json['tags'] as String?).cast<String>(),
      ),
      'notify' => NotifyAction(
        title: (json['title'] ?? '').toString(),
        body: (json['body'] ?? '').toString(),
      ),
      'tool.call' => ToolCallAction(
        toolName: (json['toolName'] ?? '').toString(),
        arguments: Json.asMap(json['arguments']),
      ),
      'reminder.create' => CreateReminderAction(
        title: (json['title'] ?? '').toString(),
        offsetMinutes: Json.asInt(json['offsetMinutes']) ?? 30,
      ),
      _ => NotifyAction(
        title: 'Automation',
        body: (json['type'] ?? 'unknown').toString(),
      ),
    };
  }
}

class AgentRunAction extends AutomationAction {
  const AgentRunAction({
    required this.prompt,
    this.agentId,
    this.mode = 'agent',
  });

  final String prompt;
  final String? agentId;
  final String mode;

  @override
  String get type => 'agent.run';

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'prompt': prompt,
    if (agentId != null) 'agentId': agentId,
    'mode': mode,
  };
}

class CreateNoteAction extends AutomationAction {
  const CreateNoteAction({
    required this.title,
    required this.content,
    this.categoryId,
    this.tags = const [],
  });

  final String title;
  final String content;
  final String? categoryId;
  final List<String> tags;

  @override
  String get type => 'note.create';

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'title': title,
    'content': content,
    if (categoryId != null) 'categoryId': categoryId,
    if (tags.isNotEmpty) 'tags': Json.encode(tags),
  };
}

class NotifyAction extends AutomationAction {
  const NotifyAction({required this.title, required this.body});

  final String title;
  final String body;

  @override
  String get type => 'notify';

  @override
  Map<String, Object?> toJson() => {'type': type, 'title': title, 'body': body};
}

class ToolCallAction extends AutomationAction {
  const ToolCallAction({required this.toolName, this.arguments = const {}});

  final String toolName;
  final Map<String, Object?> arguments;

  @override
  String get type => 'tool.call';

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'toolName': toolName,
    'arguments': arguments,
  };
}

class CreateReminderAction extends AutomationAction {
  const CreateReminderAction({required this.title, this.offsetMinutes = 30});

  final String title;
  final int offsetMinutes;

  @override
  String get type => 'reminder.create';

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'title': title,
    'offsetMinutes': offsetMinutes,
  };
}

enum AutomationStatus { idle, running, success, failed, paused }

/// What the user wants to happen when an automation finishes.
///
/// Silent is the default: a scheduled job should not interrupt the desktop
/// unless the user asked to be told about it. An explicit `notify` action is a
/// separate thing (it sends its own notification).
enum AutomationNotifyMode {
  silent,
  notify;

  static AutomationNotifyMode parse(Object? value) {
    return AutomationNotifyMode.values.firstWhere(
      (mode) => mode.name == value?.toString(),
      orElse: () => AutomationNotifyMode.silent,
    );
  }
}

class Automation {
  const Automation({
    required this.id,
    required this.name,
    this.description = '',
    this.enabled = true,
    required this.trigger,
    this.conditions = const [],
    this.actions = const [],
    this.notification = AutomationNotifyMode.silent,
    this.lastRunAt,
    this.nextRunAt,
    this.runCount = 0,
    this.status = AutomationStatus.idle,
    this.lastError,
    this.createdAt,
    this.updatedAt,
    this.meta = const {},
  });

  final String id;
  final String name;
  final String description;
  final bool enabled;
  final AutomationTrigger trigger;
  final List<AutomationCondition> conditions;
  final List<AutomationAction> actions;

  /// Whether the run shows a system notification when it finishes.
  final AutomationNotifyMode notification;
  final DateTime? lastRunAt;
  final DateTime? nextRunAt;
  final int runCount;
  final AutomationStatus status;
  final String? lastError;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final Map<String, Object?> meta;

  Automation copyWith({
    String? name,
    String? description,
    bool? enabled,
    AutomationTrigger? trigger,
    List<AutomationCondition>? conditions,
    List<AutomationAction>? actions,
    AutomationNotifyMode? notification,
    Object? lastRunAt = _unset,
    Object? nextRunAt = _unset,
    int? runCount,
    AutomationStatus? status,
    Object? lastError = _unset,
    DateTime? updatedAt,
    Map<String, Object?>? meta,
  }) {
    return Automation(
      id: id,
      name: name ?? this.name,
      description: description ?? this.description,
      enabled: enabled ?? this.enabled,
      trigger: trigger ?? this.trigger,
      conditions: conditions ?? this.conditions,
      actions: actions ?? this.actions,
      notification: notification ?? this.notification,
      lastRunAt: lastRunAt == _unset ? this.lastRunAt : lastRunAt as DateTime?,
      nextRunAt: nextRunAt == _unset ? this.nextRunAt : nextRunAt as DateTime?,
      runCount: runCount ?? this.runCount,
      status: status ?? this.status,
      lastError: lastError == _unset ? this.lastError : lastError as String?,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      meta: meta ?? this.meta,
    );
  }

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'description': description,
    'enabled': enabled ? 1 : 0,
    'trigger': Json.encode(trigger.toJson()),
    'conditions': Json.encode(conditions.map((c) => c.toJson()).toList()),
    'actions': Json.encode(actions.map((a) => a.toJson()).toList()),
    'notify_mode': notification.name,
    'last_run_at': lastRunAt?.millisecondsSinceEpoch,
    'next_run_at': nextRunAt?.millisecondsSinceEpoch,
    'run_count': runCount,
    'status': status.name,
    'last_error': lastError,
    'created_at': createdAt?.millisecondsSinceEpoch,
    'updated_at': updatedAt?.millisecondsSinceEpoch,
    'meta': Json.encode(meta),
  };

  factory Automation.fromMap(Map<String, Object?> map) => Automation(
    id: (map['id'] ?? '').toString(),
    name: (map['name'] ?? '').toString(),
    description: (map['description'] ?? '').toString(),
    enabled: Json.asInt(map['enabled']) != 0,
    trigger: AutomationTrigger.fromJson(
      Json.decodeMap(map['trigger'] as String?),
    ),
    conditions: Json.decodeList(map['conditions'] as String?)
        .whereType<Map>()
        .map((e) => AutomationCondition.fromJson(Json.asMap(e)))
        .toList(),
    notification: AutomationNotifyMode.parse(map['notify_mode']),
    actions: Json.decodeList(map['actions'] as String?)
        .whereType<Map>()
        .map((e) => AutomationAction.fromJson(Json.asMap(e)))
        .toList(),
    lastRunAt: _date(map['last_run_at']),
    nextRunAt: _date(map['next_run_at']),
    runCount: Json.asInt(map['run_count']) ?? 0,
    status: AutomationStatus.values.firstWhere(
      (s) => s.name == map['status'],
      orElse: () => AutomationStatus.idle,
    ),
    lastError: map['last_error'] as String?,
    createdAt: _date(map['created_at']),
    updatedAt: _date(map['updated_at']),
    meta: Json.decodeMap(map['meta'] as String?),
  );

  static DateTime? _date(Object? value) {
    final millis = Json.asInt(value);
    return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
  }
}

class AutomationRun {
  const AutomationRun({
    required this.id,
    required this.automationId,
    this.startedAt,
    this.finishedAt,
    this.status = AutomationStatus.running,
    this.log = '',
    this.error,
  });

  final String id;
  final String automationId;
  final DateTime? startedAt;
  final DateTime? finishedAt;
  final AutomationStatus status;
  final String log;
  final String? error;

  /// Wall-clock time the run took; null while it is still in flight.
  Duration? get duration => startedAt == null || finishedAt == null
      ? null
      : finishedAt!.difference(startedAt!);

  Map<String, Object?> toMap() => {
    'id': id,
    'automation_id': automationId,
    'started_at': startedAt?.millisecondsSinceEpoch,
    'finished_at': finishedAt?.millisecondsSinceEpoch,
    'status': status.name,
    'log': log,
    'error': error,
  };
}

const _unset = Object();
