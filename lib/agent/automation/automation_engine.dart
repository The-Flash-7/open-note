// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:async';

import 'package:uuid/uuid.dart';

import '../../core/event_bus.dart';
import '../../core/logger.dart';
import '../../core/text_tools.dart';
import '../../data/database/automation_dao.dart';
import '../../data/database/conversation_dao.dart';
import '../../domain/automation.dart';
import '../../domain/note.dart';
import '../../domain/task.dart';
import '../../services/note_service.dart';
import '../../services/settings_store.dart';
import '../../services/system_bridge.dart';
import '../../services/task_service.dart';
import '../harness/agent_harness.dart';
import '../harness/agent_types.dart';
import '../tools/tool.dart';
import '../tools/tool_deps.dart';
import '../tools/tool_registry.dart';
import 'recurrence.dart';

/// Runs scheduled and event-triggered automations. It is intentionally an
/// in-app scheduler: mobile background execution is delegated to the system
/// calendar/notifications, while desktop keeps a lightweight timer.
class AutomationEngine {
  AutomationEngine({
    required this.automations,
    required this.conversations,
    required this.noteService,
    required this.taskService,
    required this.system,
    required this.harness,
    required this.tools,
    required this.toolDependencies,
    required this.events,
    required this.settings,
    this.tickInterval = const Duration(seconds: 20),
  });

  final AutomationDao automations;
  final ConversationDao conversations;
  final NoteService noteService;
  final TaskService taskService;
  final SystemBridge system;
  final AgentHarness harness;
  final ToolRegistry tools;
  final ToolDependencies toolDependencies;
  final EventBus events;
  final SettingsStore settings;
  final Duration tickInterval;

  final Uuid _uuid = const Uuid();
  Timer? _timer;
  bool _ticking = false;
  final Set<String> _active = {};

  void start() {
    _timer?.cancel();
    // A run that was in flight when the app quit leaves `running` in the row;
    // recover it before the first tick so the schedule is not stuck.
    unawaited(automations.recoverInterruptedRuns());
    _timer = Timer.periodic(tickInterval, (_) => tick());
    events.onAny(_onEvent);
    Timer(const Duration(seconds: 4), tick);
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  void dispose() => stop();

  Future<void> tick() async {
    if (_ticking) return;
    _ticking = true;
    try {
      await _dispatchReminders();
      final due = await automations.due(DateTime.now());
      for (final automation in due) {
        await _run(automation, trigger: 'schedule');
      }
    } catch (error, stack) {
      AppLogger.instance.warn(
        'automation',
        'Scheduler tick failed',
        error: error,
        stackTrace: stack,
      );
    } finally {
      _ticking = false;
    }
  }

  Future<void> _dispatchReminders() async {
    try {
      final due = await taskService.dueNow();
      for (final task in due) {
        if (await taskService.dao.wasReminded(task)) continue;
        await system.notify(title: task.title, body: task.detail ?? '任务提醒');
        await taskService.dao.markReminded(task.id);
        events.publish(
          DomainEvent(
            type: 'task.reminded',
            payload: {'taskId': task.id, 'title': task.title},
          ),
        );
      }
    } catch (error, stack) {
      AppLogger.instance.warn(
        'automation',
        'Reminder dispatch failed',
        error: error,
        stackTrace: stack,
      );
    }
  }

  Future<void> runNow(String id) async {
    final automation = await automations.get(id);
    if (automation == null) return;
    await _run(automation, trigger: 'manual');
  }

  /// Whether this automation is executing right now.
  ///
  /// The card uses it to swap the run button for a spinner: the database row
  /// also flips to `running`, but the list is not polling, so the in-memory
  /// set is what keeps a second click from queueing another run.
  bool isRunning(String id) => _active.contains(id);

  Future<void> _run(Automation automation, {required String trigger}) async {
    if (_active.contains(automation.id)) return;
    _active.add(automation.id);
    final runId = _uuid.v4();
    final startedAt = DateTime.now();
    final log = StringBuffer();
    var status = AutomationStatus.success;
    String? error;

    await automations.setNextRun(
      automation.id,
      status: AutomationStatus.running,
    );
    // Record the run up front so the log shows it while it is still going
    // (and so a crash leaves a visible, unfinished entry).
    await automations.recordRun(
      AutomationRun(
        id: runId,
        automationId: automation.id,
        startedAt: startedAt,
        status: AutomationStatus.running,
      ),
    );
    events.publish(
      DomainEvent(
        type: 'automation.started',
        payload: {
          'automationId': automation.id,
          'name': automation.name,
          'trigger': trigger,
          'runId': runId,
        },
      ),
    );
    try {
      for (final action in automation.actions) {
        try {
          final result = await _executeAction(automation, action, trigger);
          log.writeln('✓ ${action.type}${result == null ? '' : '：$result'}');
        } catch (actionError) {
          status = AutomationStatus.failed;
          error = actionError.toString();
          log.writeln('✗ ${action.type}：$actionError');
        }
      }
    } catch (runError) {
      status = AutomationStatus.failed;
      error = runError.toString();
      log.writeln('✗ $runError');
    } finally {
      final finishedAt = DateTime.now();
      DateTime? next;
      if (automation.trigger is ScheduleTrigger) {
        final schedule = automation.trigger as ScheduleTrigger;
        final rule = RecurrenceRule.parse(schedule.rrule);
        next = rule.next(finishedAt, startsAt: schedule.startsAt);
      }
      final updated = automation.copyWith(
        lastRunAt: startedAt,
        nextRunAt: next,
        runCount: automation.runCount + 1,
        status: status,
        lastError: error,
        updatedAt: finishedAt,
      );
      await automations.upsert(updated);
      await automations.recordRun(
        AutomationRun(
          id: runId,
          automationId: automation.id,
          startedAt: startedAt,
          finishedAt: finishedAt,
          status: status,
          log: log.toString().trim(),
          error: error,
        ),
      );
      events.publish(
        DomainEvent(
          type: 'automation.completed',
          payload: {
            'automationId': automation.id,
            'name': automation.name,
            'status': status.name,
            'runId': runId,
          },
        ),
      );
      _active.remove(automation.id);
      if (automation.notification == AutomationNotifyMode.notify) {
        await _notifyFinished(automation, status, log.toString(), error);
      }
    }
  }

  Future<String?> _executeAction(
    Automation automation,
    AutomationAction action,
    String trigger,
  ) async {
    return switch (action) {
      AgentRunAction() => _runAgent(automation, action),
      CreateNoteAction() => _createNote(automation, action),
      NotifyAction() => _notify(action),
      ToolCallAction() => _callTool(automation, action),
      CreateReminderAction() => _createReminder(action),
    };
  }

  Future<String?> _runAgent(
    Automation automation,
    AgentRunAction action,
  ) async {
    final conversation = await conversations.create(
      title: TextTools.truncate('自动化 · ${automation.name}', 40),
      mode: 'agent',
    );
    String text = '';
    // The run log is read by a human, so it records what the agent actually
    // did: one line per tool call with its outcome, then the answer itself.
    // Without the steps the log started with the answer's own markdown table
    // header, which read as an empty record.
    final steps = <String>[];
    await for (final event in harness.run(
      AgentRunRequest(
        conversationId: conversation.id,
        userMessage: _template(action.prompt, input: automation.description),
        mode: AgentMode.agent,
        approvalHandler: (request) async {
          // Automations cannot ask a human. Deny destructive actions; allow
          // read-only and ordinary note operations.
          if (request.tool.risk == ToolRisk.high) {
            return const ApprovalDecision(
              approved: false,
              reason: '自动化不允许高风险操作',
            );
          }
          return const ApprovalDecision(approved: true);
        },
      ),
    )) {
      if (event is ToolCallFinished) {
        final label = tools.get(event.call.name)?.label ?? event.call.name;
        final summary = _oneLine(event.result.content, 120);
        steps.add(
          '${event.result.ok ? '✓' : '✗'} $label'
          '${summary.isEmpty ? '' : '：$summary'}',
        );
      }
      if (event is RunFinished) text = event.result.text;
      if (event is RunFailed) throw StateError(event.message);
    }
    final answer = _stripLeadingNoise(text);
    final buffer = StringBuffer();
    for (final step in steps.take(8)) {
      buffer.writeln(step);
    }
    if (steps.length > 8) buffer.writeln('… 其余 ${steps.length - 8} 步已省略');
    if (answer.isNotEmpty) {
      if (buffer.isNotEmpty) buffer.writeln();
      buffer.write(TextTools.truncate(answer, 1200));
    }
    final log = buffer.toString().trim();
    // The first line doubles as the one-line result on the automation card.
    return TextTools.truncate(log.isEmpty ? '已完成' : log, 1200);
  }

  /// Collapses whitespace and drops markdown noise so a tool result fits on one
  /// log line.
  String _oneLine(String text, int max) {
    final flat = text
        .replaceAll(RegExp(r'```[\s\S]*?```'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return flat.length > max ? '${flat.substring(0, max)}…' : flat;
  }

  /// Removes the leading headings or table scaffolding a model sometimes starts
  /// its answer with, so a preview never shows just "## 结果 | 项目 | 内容".
  String _stripLeadingNoise(String text) {
    final lines = text.split('\n');
    var index = 0;
    while (index < lines.length) {
      final line = lines[index].trim();
      if (line.isEmpty ||
          line.startsWith('#') ||
          line.startsWith('|') ||
          RegExp(r'^[-=]{3,}$').hasMatch(line)) {
        index++;
        continue;
      }
      break;
    }
    return lines.sublist(index).join('\n').trim();
  }

  Future<String?> _createNote(
    Automation automation,
    CreateNoteAction action,
  ) async {
    final note = await noteService.create(
      title: _template(action.title, input: automation.description),
      content: _template(action.content, input: automation.description),
      categoryId: action.categoryId,
      tags: action.tags,
      sourceType: NoteSourceType.ai,
    );
    return note.title;
  }

  Future<String?> _notify(NotifyAction action) async {
    await system.notify(title: action.title, body: action.body);
    return action.title;
  }

  Future<String?> _callTool(
    Automation automation,
    ToolCallAction action,
  ) async {
    final tool = tools.get(action.toolName);
    if (tool == null) return '未知工具';
    if (tool.risk == ToolRisk.high) {
      throw StateError('自动化不允许高风险工具 ${tool.name}');
    }
    final context = ToolContext(
      dependencies: toolDependencies,
      runId: 'automation_${automation.id}',
      conversationId: '',
      userMessage: automation.description,
      mode: 'agent',
    );
    final result = await tools.execute(
      tool,
      action.arguments.cast<String, dynamic>(),
      context,
    );
    if (!result.ok) throw StateError(result.error ?? '工具执行失败');
    return TextTools.truncate(result.content, 200);
  }

  Future<String?> _createReminder(CreateReminderAction action) async {
    final task = await taskService.create(
      title: action.title,
      dueAt: DateTime.now().add(Duration(minutes: action.offsetMinutes)),
      source: TaskSource.automation,
    );
    return task.title;
  }

  /// Tells the user a run finished, but only when they asked to be told.
  ///
  /// A silent automation stays silent even when it fails, so a flaky nightly
  /// job cannot spam the notification centre; failures are read in the run log
  /// and on the card status instead.
  Future<void> _notifyFinished(
    Automation automation,
    AutomationStatus status,
    String log,
    String? error,
  ) async {
    try {
      final body = status == AutomationStatus.failed
          ? '执行失败：${TextTools.truncate(error ?? '未知错误', 160)}'
          : TextTools.truncate(log.trim().isEmpty ? '已执行完成' : log.trim(), 160);
      await system.notify(title: automation.name, body: body);
    } catch (notifyError, stack) {
      AppLogger.instance.warn(
        'automation',
        'Completion notification failed',
        error: notifyError,
        stackTrace: stack,
      );
    }
  }

  String _template(String value, {String? input}) {
    final now = DateTime.now();
    return value
        .replaceAll('{{input}}', input ?? '')
        .replaceAll(
          '{{date}}',
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}',
        )
        .replaceAll(
          '{{time}}',
          '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
        );
  }

  void _onEvent(AppEvent event) {
    unawaited(_handleEvent(event));
  }

  Future<void> _handleEvent(AppEvent event) async {
    try {
      final all = await automations.list(includeDisabled: false);
      for (final automation in all) {
        final trigger = automation.trigger;
        if (trigger is EventTrigger && trigger.eventType == event.type) {
          if (_matchesFilters(trigger.filters, event.payload)) {
            await _run(automation, trigger: 'event:${event.type}');
          }
        } else if (trigger is KeywordTrigger &&
            event.type == 'conversation.message') {
          final text = event.payload['text']?.toString() ?? '';
          if (trigger.keywords.any(text.contains)) {
            await _run(automation, trigger: 'keyword');
          }
        }
      }
    } catch (error, stack) {
      AppLogger.instance.warn(
        'automation',
        'Event handling failed',
        error: error,
        stackTrace: stack,
      );
    }
  }

  bool _matchesFilters(
    Map<String, Object?> filters,
    Map<String, Object?> payload,
  ) {
    for (final entry in filters.entries) {
      if (payload[entry.key]?.toString() != entry.value?.toString())
        return false;
    }
    return true;
  }
}
