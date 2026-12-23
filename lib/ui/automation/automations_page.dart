// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart' hide Text;
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';

import '../../app/app_scope.dart';
import '../../core/event_bus.dart';
import '../../domain/automation.dart';
import '../common/formats.dart';
import '../components/app_dialog.dart';
import '../components/app_toast.dart';
import '../components/empty_state.dart';
import '../markdown/markdown_view.dart';
import '../shell/section_body.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';

class AutomationsPage extends StatefulWidget {
  const AutomationsPage({super.key});

  @override
  State<AutomationsPage> createState() => _AutomationsPageState();
}

class _AutomationsPageState extends State<AutomationsPage>
    implements SectionRefreshable {
  List<Automation> _items = [];
  final Map<String, AutomationRun> _lastRuns = {};

  /// Runs that started in this session. The engine flips the database row to
  /// `running` too, but the list is not polling, so a second click could
  /// otherwise queue another run for the same automation.
  final Set<String> _running = {};
  bool _loading = true;

  /// Distinguishes "nothing loaded yet" from "loaded and empty". The empty
  /// state used to count as a reason to show the spinner again, so revisiting
  /// an empty 自动化 page flashed once per visit.
  bool _loadedOnce = false;
  bool _inFlight = false;
  bool _wired = false;
  EventBus? _events;
  late final EventHandler _startedHandler = (event) => _onRunEvent(event, true);
  late final EventHandler _finishedHandler = (event) =>
      _onRunEvent(event, false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_wired) return;
    _wired = true;
    final services = AppScope.servicesOf(context);
    _events = services.events;
    services.events.on('automation.started', _startedHandler);
    services.events.on('automation.completed', _finishedHandler);
    _load();
  }

  @override
  void dispose() {
    _events?.off('automation.started', _startedHandler);
    _events?.off('automation.completed', _finishedHandler);
    super.dispose();
  }

  void _onRunEvent(AppEvent event, bool started) {
    final id = event.payload['automationId']?.toString();
    if (id == null || id.isEmpty) return;
    if (!mounted) return;
    setState(() {
      if (started) {
        _running.add(id);
      } else {
        _running.remove(id);
      }
    });
    _load(silent: true);
  }

  Future<void> _load({bool silent = false}) async {
    if (!mounted || _inFlight) return;
    _inFlight = true;
    if (!silent && !_loadedOnce) setState(() => _loading = true);
    try {
      final services = AppScope.servicesOf(context);
      final items = await services.automations.list();
      final lastRuns = <String, AutomationRun>{};
      for (final item in items) {
        final runs = await services.automations.runs(item.id, limit: 1);
        if (runs.isNotEmpty) lastRuns[item.id] = runs.first;
      }
      if (!mounted) return;
      setState(() {
        _items = items;
        _lastRuns
          ..clear()
          ..addAll(lastRuns);
        _running.removeWhere(
          (id) =>
              !services.automationEngine.isRunning(id) &&
              !items.any(
                (item) =>
                    item.id == id && item.status == AutomationStatus.running,
              ),
        );
        for (final item in items) {
          if (services.automationEngine.isRunning(item.id)) {
            _running.add(item.id);
          }
        }
        _loading = false;
        _loadedOnce = true;
      });
    } finally {
      _inFlight = false;
    }
  }

  @override
  void refreshSection() {
    _load(silent: true);
  }

  Future<void> _create() async {
    final draft = await showDialog<_AutomationDraft>(
      context: context,
      builder: (context) => const _AutomationDialog(),
    );
    if (draft == null) return;
    final now = DateTime.now();
    final next = _nextRun(draft.hour, draft.minute, draft.weekdays, now);
    final automation = Automation(
      id: 'auto_${now.millisecondsSinceEpoch}',
      name: draft.name,
      description: draft.prompt,
      enabled: true,
      notification: draft.notification,
      trigger: ScheduleTrigger(rrule: _rrule(draft)),
      actions: [AgentRunAction(prompt: draft.prompt)],
      nextRunAt: next,
      createdAt: now,
      updatedAt: now,
    );
    await AppScope.servicesOf(context).automations.upsert(automation);
    await _load(silent: true);
    if (mounted) {
      AppToast.show(context, '自动化已创建', type: AppToastType.success);
    }
  }

  Future<void> _edit(Automation automation) async {
    final draft = await showDialog<_AutomationDraft>(
      context: context,
      builder: (context) => _AutomationDialog(automation: automation),
    );
    if (draft == null) return;
    final now = DateTime.now();
    final schedule = automation.trigger is ScheduleTrigger;
    final next = schedule
        ? _nextRun(draft.hour, draft.minute, draft.weekdays, now)
        : automation.nextRunAt;
    final updated = automation.copyWith(
      name: draft.name,
      description: draft.prompt,
      notification: draft.notification,
      trigger: schedule ? ScheduleTrigger(rrule: _rrule(draft)) : null,
      nextRunAt: next,
      actions: [
        for (final action in automation.actions)
          action is AgentRunAction
              ? AgentRunAction(prompt: draft.prompt, mode: action.mode)
              : action,
      ],
      updatedAt: now,
    );
    await AppScope.servicesOf(context).automations.upsert(updated);
    await _load(silent: true);
    if (mounted) {
      AppToast.show(context, '自动化已更新', type: AppToastType.success);
    }
  }

  String _rrule(_AutomationDraft draft) => draft.weekdays.isEmpty
      ? 'FREQ=DAILY;BYHOUR=${draft.hour};BYMINUTE=${draft.minute}'
      : 'FREQ=WEEKLY;BYDAY=${draft.weekdays.map(_weekdayCode).join(',')};'
            'BYHOUR=${draft.hour};BYMINUTE=${draft.minute}';

  DateTime _nextRun(int hour, int minute, Set<int> weekdays, DateTime now) {
    var candidate = DateTime(now.year, now.month, now.day, hour, minute);
    if (weekdays.isEmpty) {
      if (!candidate.isAfter(now))
        candidate = candidate.add(const Duration(days: 1));
      return candidate;
    }
    for (var i = 0; i < 8; i++) {
      final day = candidate.add(Duration(days: i));
      if (weekdays.contains(day.weekday) && day.isAfter(now)) {
        return DateTime(day.year, day.month, day.day, hour, minute);
      }
    }
    return candidate.add(const Duration(days: 1));
  }

  String _weekdayCode(int weekday) =>
      const ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'][weekday - 1];

  Future<void> _runNow(Automation item) async {
    if (_running.contains(item.id)) return;
    setState(() => _running.add(item.id));
    try {
      await AppScope.servicesOf(context).automationEngine.runNow(item.id);
    } finally {
      if (mounted) {
        setState(() => _running.remove(item.id));
        await _load(silent: true);
      }
    }
    if (mounted) {
      // Read the row back instead of trusting the in-memory list: an event
      // handler may already be reloading it, and the toast must not lie.
      final refreshed = await AppScope.servicesOf(
        context,
      ).automations.get(item.id);
      final failed = refreshed?.status == AutomationStatus.failed;
      AppToast.show(
        context,
        failed ? '自动化执行失败，可在运行记录里查看原因' : '自动化已执行',
        type: failed ? AppToastType.error : AppToastType.success,
      );
    }
  }

  Future<void> _showRuns(Automation item) async {
    final runs = await AppScope.servicesOf(
      context,
    ).automations.runs(item.id, limit: 20);
    if (!mounted) return;
    await showAppDialog<void>(
      context: context,
      title: '运行记录 · ${item.name}',
      description: '每次执行的时间、耗时与结果；只保留最近 20 次。',
      maxWidth: 560,
      child: SizedBox(
        height: 420,
        child: runs.isEmpty
            ? Center(
                child: Text(
                  '还没有运行记录',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.palette.textTertiary,
                  ),
                ),
              )
            : ListView.separated(
                itemCount: runs.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, index) => _RunRow(
                  run: runs[index],
                  running: _running.contains(item.id) && index == 0,
                ),
              ),
      ),
    );
  }

  Future<void> _delete(Automation item) async {
    if (await showConfirmDialog(
      context,
      title: '删除自动化？',
      message: '「${item.name}」及其运行记录将被删除。',
      confirmLabel: '删除',
      destructive: true,
    )) {
      await AppScope.servicesOf(context).automations.delete(item.id);
      await _load(silent: true);
    }
  }

  Future<void> _toggle(Automation item, bool value) async {
    await AppScope.servicesOf(
      context,
    ).automations.upsert(item.copyWith(enabled: value));
    await _load(silent: true);
  }

  bool _isRunning(Automation item) =>
      _running.contains(item.id) ||
      item.status == AutomationStatus.running ||
      AppScope.servicesOf(context).automationEngine.isRunning(item.id);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ColoredBox(
      color: palette.canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 24, 20, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '自动化',
                        style: Theme.of(context).textTheme.displaySmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '让 Cici 按计划或事件自动整理、提醒与汇总',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                FilledButton.icon(
                  onPressed: _create,
                  icon: const Icon(Icons.add_rounded, size: 17),
                  label: const Text('新建自动化'),
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                : _items.isEmpty
                ? EmptyState(
                    icon: Icons.bolt_rounded,
                    title: '还没有自动化',
                    description: '例如：每天早上 9 点汇总昨天新增的笔记，或每周五生成周报草稿',
                    action: FilledButton.icon(
                      onPressed: _create,
                      icon: const Icon(Icons.add_rounded, size: 17),
                      label: const Text('创建第一个自动化'),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(28, 4, 28, 40),
                    itemCount: _items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final item = _items[index];
                      return _AutomationCard(
                        automation: item,
                        running: _isRunning(item),
                        lastRun: _lastRuns[item.id],
                        onRun: () => _runNow(item),
                        onShowRuns: () => _showRuns(item),
                        onEdit: () => _edit(item),
                        onToggle: (value) => _toggle(item, value),
                        onDelete: () => _delete(item),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _AutomationCard extends StatelessWidget {
  const _AutomationCard({
    required this.automation,
    required this.running,
    required this.lastRun,
    required this.onToggle,
    required this.onDelete,
    required this.onRun,
    required this.onShowRuns,
    required this.onEdit,
  });

  final Automation automation;
  final bool running;
  final AutomationRun? lastRun;
  final ValueChanged<bool> onToggle;
  final VoidCallback onDelete;
  final VoidCallback onRun;
  final VoidCallback onShowRuns;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final trigger = automation.trigger;
    final schedule = trigger is ScheduleTrigger
        ? _describeRrule(trigger.rrule)
        : trigger is EventTrigger
        ? '事件：${trigger.eventType}'
        : trigger is KeywordTrigger
        ? '关键词：${trigger.keywords.join('、')}'
        : '手动触发';
    final meta = StringBuffer(
      automation.nextRunAt == null
          ? '下次运行：未安排'
          : '下次运行：${Formats.dateTime(automation.nextRunAt)}',
    );
    meta.write(' · 已运行 ${automation.runCount} 次');
    final duration = lastRun?.duration;
    if (duration != null) meta.write(' · 上次用时 ${_duration(duration)}');
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusMD),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: palette.brandSoft,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              Icons.bolt_rounded,
              size: 19,
              color: palette.brandStrong,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        automation.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _StatusChip(
                      status: running
                          ? AutomationStatus.running
                          : automation.status,
                    ),
                    const SizedBox(width: 6),
                    _NotifyChip(mode: automation.notification),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  schedule,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: palette.textSecondary),
                ),
                const SizedBox(height: 4),
                InkWell(
                  onTap: onShowRuns,
                  borderRadius: BorderRadius.circular(4),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.receipt_long_outlined,
                          size: 11,
                          color: palette.textTertiary,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            meta.toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color: palette.textTertiary,
                                  fontSize: 10,
                                ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '运行记录',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: palette.brandStrong,
                                fontSize: 10,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (running)
            Tooltip(
              message: context.tr('正在运行…'),
              // Same 48px footprint as the play button, switch and overflow
              // menu it replaces, so the ring sits on the row's center line
              // instead of a few pixels above it.
              child: const SizedBox(
                width: 40,
                height: 48,
                child: Center(
                  child: SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              ),
            )
          else
            IconButton(
              tooltip: context.tr('立即运行'),
              onPressed: onRun,
              icon: Icon(
                Icons.play_arrow_rounded,
                size: 18,
                color: palette.brandStrong,
              ),
            ),
          Switch.adaptive(value: automation.enabled, onChanged: onToggle),
          PopupMenuButton<String>(
            tooltip: context.tr('更多'),
            onSelected: (value) {
              if (value == 'edit') onEdit();
              if (value == 'delete') onDelete();
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'edit',
                child: Row(
                  children: [
                    Icon(
                      Icons.tune_rounded,
                      size: 15,
                      color: palette.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    const Text('编辑'),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'delete',
                child: Row(
                  children: [
                    Icon(
                      Icons.delete_outline_rounded,
                      size: 15,
                      color: palette.danger,
                    ),
                    const SizedBox(width: 8),
                    const Text('删除'),
                  ],
                ),
              ),
            ],
            icon: Icon(
              Icons.more_horiz_rounded,
              size: 17,
              color: palette.textTertiary,
            ),
          ),
        ],
      ),
    );
  }

  String _describeRrule(String rrule) {
    final hour = RegExp(r'BYHOUR=(\d+)').firstMatch(rrule)?.group(1) ?? '9';
    final minute =
        RegExp(r'BYMINUTE=(\d+)').firstMatch(rrule)?.group(1) ?? '00';
    if (rrule.startsWith('FREQ=DAILY')) {
      return '每天 $hour:${minute.padLeft(2, '0')}';
    }
    if (rrule.startsWith('FREQ=WEEKLY')) {
      final days = RegExp(r'BYDAY=([^;]+)').firstMatch(rrule)?.group(1) ?? '';
      return '每周 $days $hour:${minute.padLeft(2, '0')}';
    }
    return rrule;
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final AutomationStatus status;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (label, color) = switch (status) {
      AutomationStatus.idle => ('待运行', palette.textTertiary),
      AutomationStatus.running => ('运行中', palette.brandStrong),
      AutomationStatus.success => ('成功', palette.success),
      AutomationStatus.failed => ('失败', palette.danger),
      AutomationStatus.paused => ('已暂停', palette.textTertiary),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: Theme.of(
          context,
        ).textTheme.labelSmall?.copyWith(fontSize: 8.5, color: color),
      ),
    );
  }
}

class _NotifyChip extends StatelessWidget {
  const _NotifyChip({required this.mode});

  final AutomationNotifyMode mode;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final silent = mode == AutomationNotifyMode.silent;
    return Tooltip(
      message: context.tr(silent ? '完成后不弹系统通知' : '完成后显示系统通知'),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            silent
                ? Icons.notifications_off_outlined
                : Icons.notifications_active_outlined,
            size: 11,
            color: palette.textTertiary,
          ),
          const SizedBox(width: 3),
          Text(
            silent ? '静默执行' : '显示通知',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontSize: 9,
              color: palette.textTertiary,
            ),
          ),
        ],
      ),
    );
  }
}

/// The full log of one run, with the markdown table the agent wrote rendered
/// as a table instead of a wall of pipes.
Future<void> _showRunLog(BuildContext context, AutomationRun run) {
  return showAppDialog<void>(
    context: context,
    title: '运行日志',
    description: Formats.dateTime(run.startedAt),
    maxWidth: 560,
    child: SizedBox(
      height: 420,
      child: SingleChildScrollView(child: MarkdownView(data: run.log.trim())),
    ),
  );
}

class _RunRow extends StatelessWidget {
  const _RunRow({required this.run, required this.running});

  final AutomationRun run;
  final bool running;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final (label, color) = switch (run.status) {
      AutomationStatus.running => ('运行中', palette.brandStrong),
      AutomationStatus.success => ('成功', palette.success),
      AutomationStatus.failed => ('失败', palette.danger),
      _ => (run.status.name, palette.textTertiary),
    };
    final duration = run.duration;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusMD),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 7),
              Text(
                Formats.dateTime(run.startedAt),
                style: theme.textTheme.labelMedium?.copyWith(fontSize: 11),
              ),
              const SizedBox(width: 8),
              Text(
                running
                    ? '执行中'
                    : duration == null
                    ? '—'
                    : '用时 ${_duration(duration)}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.textTertiary,
                  fontSize: 10,
                ),
              ),
              const Spacer(),
              Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: color,
                  fontSize: 10,
                ),
              ),
            ],
          ),
          if (run.error != null && run.error!.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              run.error!,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: palette.danger,
                fontSize: 11,
              ),
            ),
          ],
          if (run.log.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: palette.surfaceSunken,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    run.log.trim(),
                    maxLines: 8,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10,
                      height: 1.5,
                      color: palette.textSecondary,
                    ),
                  ),
                  if (run.log.trim().length > 320) ...[
                    const SizedBox(height: 2),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: () => _showRunLog(context, run),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          minimumSize: const Size(0, 26),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text('展开完整日志'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

String _duration(Duration value) {
  if (value.inMilliseconds < 1000) return '${value.inMilliseconds} ms';
  if (value.inSeconds < 60) {
    final seconds = value.inMilliseconds / 1000;
    return '${seconds.toStringAsFixed(seconds < 10 ? 1 : 0)} 秒';
  }
  final minutes = value.inMinutes;
  final seconds = value.inSeconds % 60;
  return '$minutes 分 $seconds 秒';
}

class _AutomationDraft {
  const _AutomationDraft({
    required this.name,
    required this.prompt,
    required this.hour,
    required this.minute,
    required this.weekdays,
    required this.notification,
  });
  final String name;
  final String prompt;
  final int hour;
  final int minute;
  final Set<int> weekdays;
  final AutomationNotifyMode notification;
}

class _AutomationDialog extends StatefulWidget {
  const _AutomationDialog({this.automation});

  final Automation? automation;

  @override
  State<_AutomationDialog> createState() => _AutomationDialogState();
}

class _AutomationDialogState extends State<_AutomationDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.automation?.name ?? '',
  );
  late final TextEditingController _prompt = TextEditingController(
    text: widget.automation?.description ?? '',
  );
  late TimeOfDay _time = _initialTime();
  late final Set<int> _weekdays = _initialWeekdays();
  late AutomationNotifyMode _notification =
      widget.automation?.notification ?? AutomationNotifyMode.silent;

  bool get _editing => widget.automation != null;

  /// Editing keeps the existing trigger when it is not a schedule; only
  /// schedule automations expose the time/weekday controls.
  bool get _scheduleEditable =>
      widget.automation == null ||
      widget.automation!.trigger is ScheduleTrigger;

  TimeOfDay _initialTime() {
    final trigger = widget.automation?.trigger;
    if (trigger is ScheduleTrigger) {
      final hour =
          int.tryParse(
            RegExp(r'BYHOUR=(\d+)').firstMatch(trigger.rrule)?.group(1) ?? '',
          ) ??
          9;
      final minute =
          int.tryParse(
            RegExp(r'BYMINUTE=(\d+)').firstMatch(trigger.rrule)?.group(1) ?? '',
          ) ??
          0;
      return TimeOfDay(hour: hour, minute: minute);
    }
    return const TimeOfDay(hour: 9, minute: 0);
  }

  Set<int> _initialWeekdays() {
    final trigger = widget.automation?.trigger;
    if (trigger is! ScheduleTrigger ||
        !trigger.rrule.startsWith('FREQ=WEEKLY')) {
      return {};
    }
    final days =
        RegExp(r'BYDAY=([^;]+)').firstMatch(trigger.rrule)?.group(1) ?? '';
    const codes = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
    return {
      for (var i = 0; i < codes.length; i++)
        if (days.split(',').contains(codes[i])) i + 1,
    };
  }

  @override
  void dispose() {
    _name.dispose();
    _prompt.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppDialog(
      title: _editing ? '编辑自动化' : '新建自动化',
      description: _editing
          ? '修改名称、指令、时间与通知方式；运行记录会保留。'
          : '到点后 Cici 会自动执行这条指令，并把结果留在对话/笔记里。',
      maxWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _name,
            decoration: InputDecoration(labelText: context.tr('名称')),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _prompt,
            maxLines: 4,
            decoration: InputDecoration(
              labelText: context.tr('给 Cici 的指令'),
              hintText: context.tr('例如：汇总昨天新增的笔记，列出 3 个值得跟进的事项。'),
              alignLabelWithHint: true,
            ),
          ),
          if (_scheduleEditable) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    final value = await showTimePicker(
                      context: context,
                      initialTime: _time,
                    );
                    if (value != null) setState(() => _time = value);
                  },
                  icon: const Icon(Icons.schedule_rounded, size: 16),
                  label: Text(
                    '${_time.hour.toString().padLeft(2, '0')}:'
                    '${_time.minute.toString().padLeft(2, '0')}',
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  _weekdays.isEmpty ? '每天' : '每周指定日',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 5,
              children: [
                for (var day = 1; day <= 7; day++)
                  FilterChip(
                    label: Text(
                      const ['一', '二', '三', '四', '五', '六', '日'][day - 1],
                    ),
                    selected: _weekdays.contains(day),
                    onSelected: (value) {
                      setState(() {
                        if (value) {
                          _weekdays.add(day);
                        } else {
                          _weekdays.remove(day);
                        }
                      });
                    },
                  ),
              ],
            ),
          ] else
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Text(
                '触发方式由原来的设置决定，编辑不会改变它。',
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
              ),
            ),
          const SizedBox(height: 16),
          Text(
            '完成后',
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: _NotifyOption(
                  icon: Icons.notifications_off_outlined,
                  title: '静默执行',
                  subtitle: '不弹系统通知，只记录到运行日志',
                  selected: _notification == AutomationNotifyMode.silent,
                  onTap: () => setState(
                    () => _notification = AutomationNotifyMode.silent,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _NotifyOption(
                  icon: Icons.notifications_active_outlined,
                  title: '显示通知',
                  subtitle: '完成时发一条系统通知',
                  selected: _notification == AutomationNotifyMode.notify,
                  onTap: () => setState(
                    () => _notification = AutomationNotifyMode.notify,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '默认静默；创建后可以在卡片右侧的「编辑」里随时修改。',
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: palette.textTertiary),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: Text(_editing ? '保存' : '创建')),
      ],
    );
  }

  void _submit() {
    if (_name.text.trim().isEmpty || _prompt.text.trim().isEmpty) return;
    Navigator.of(context).pop(
      _AutomationDraft(
        name: _name.text.trim(),
        prompt: _prompt.text.trim(),
        hour: _time.hour,
        minute: _time.minute,
        weekdays: _weekdays,
        notification: _notification,
      ),
    );
  }
}

class _NotifyOption extends StatelessWidget {
  const _NotifyOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTokens.radiusMD),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
        decoration: BoxDecoration(
          color: selected ? palette.brandSoft.withValues(alpha: 0.55) : null,
          borderRadius: BorderRadius.circular(AppTokens.radiusMD),
          border: Border.all(
            color: selected
                ? palette.brand.withValues(alpha: 0.55)
                : palette.border,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              icon,
              size: 15,
              color: selected ? palette.brandStrong : palette.textTertiary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: selected
                          ? palette.brandStrong
                          : palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      fontSize: 9.5,
                      color: palette.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
