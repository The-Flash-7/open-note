// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/material.dart' hide Text;
import '../components/app_text.dart';
import '../i18n/app_localizations.dart';

import '../../app/app_scope.dart';
import '../../app/app_state.dart';
import '../../domain/task.dart';
import '../common/formats.dart';
import '../components/app_dialog.dart';
import '../components/app_toast.dart';
import '../components/empty_state.dart';
import '../shell/section_body.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';

class TasksPage extends StatefulWidget {
  const TasksPage({super.key, required this.appState});
  final AppState appState;

  @override
  State<TasksPage> createState() => _TasksPageState();
}

class _TasksPageState extends State<TasksPage> implements SectionRefreshable {
  List<TaskItem> _tasks = [];
  bool _loading = true;
  TaskStatus? _filter = TaskStatus.open;

  bool _wired = false;
  bool _inFlight = false;

  /// Only the very first load may blank the body: an empty list is a loaded
  /// state, not a reason to show the spinner again on every dependency change.
  bool _hasLoaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_wired) return;
    _wired = true;
    for (final type in ['task.created', 'task.completed', 'task.deleted']) {
      AppScope.servicesOf(context).events.on(type, (_) => _load());
    }
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!mounted || _inFlight) return;
    _inFlight = true;
    // Only the first load blanks the body; a refresh keeps the rows on screen
    // so coming back to the section does not flash.
    if (!silent && !_hasLoaded) setState(() => _loading = true);
    try {
      final tasks = await AppScope.servicesOf(
        context,
      ).taskService.list(status: _filter);
      if (!mounted) return;
      setState(() {
        _tasks = tasks;
        _loading = false;
        _hasLoaded = true;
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
    final draft = await showDialog<_TaskDraft>(
      context: context,
      builder: (context) => const _TaskEditorDialog(),
    );
    if (draft == null) return;
    await AppScope.servicesOf(context).taskService.create(
      title: draft.title,
      detail: draft.detail,
      dueAt: draft.dueAt,
      priority: draft.priority,
      source: TaskSource.manual,
    );
    await _load();
    if (mounted) {
      AppToast.show(context, '任务已创建', type: AppToastType.success);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final services = AppScope.servicesOf(context);
    return ColoredBox(
      color: palette.canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 24, 20, 12),
            child: Row(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '任务与提醒',
                      style: Theme.of(context).textTheme.displaySmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '把笔记里的承诺变成可执行的下一步',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: _create,
                  icon: const Icon(Icons.add_rounded, size: 17),
                  label: const Text('新建任务'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Row(
              children: [
                _TaskFilter(
                  label: '待办',
                  selected: _filter == TaskStatus.open,
                  onTap: () {
                    setState(() => _filter = TaskStatus.open);
                    _load();
                  },
                ),
                const SizedBox(width: 6),
                _TaskFilter(
                  label: '已完成',
                  selected: _filter == TaskStatus.done,
                  onTap: () {
                    setState(() => _filter = TaskStatus.done);
                    _load();
                  },
                ),
                const SizedBox(width: 6),
                _TaskFilter(
                  label: '全部',
                  selected: _filter == null,
                  onTap: () {
                    setState(() => _filter = null);
                    _load();
                  },
                ),
                const Spacer(),
                FutureBuilder<int>(
                  future: services.taskService.todayCount(),
                  builder: (context, snapshot) => Text(
                    '今天 ${snapshot.data ?? 0} 项',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: palette.textTertiary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                : _tasks.isEmpty
                ? EmptyState(
                    icon: Icons.checklist_rounded,
                    title: _filter == TaskStatus.done ? '还没有完成的任务' : '没有待办任务',
                    description: '从笔记里提取承诺，或手动创建一个任务',
                    action: FilledButton.icon(
                      onPressed: _create,
                      icon: const Icon(Icons.add_rounded, size: 17),
                      label: const Text('新建任务'),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(28, 4, 28, 40),
                    itemCount: _tasks.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) => _TaskCard(
                      task: _tasks[index],
                      onToggle: () async {
                        final task = _tasks[index];
                        if (task.status == TaskStatus.done) {
                          await services.taskService.reopen(task.id);
                        } else {
                          await services.taskService.complete(task.id);
                        }
                        await _load();
                      },
                      onDelete: () async {
                        if (await showConfirmDialog(
                          context,
                          title: '删除任务？',
                          message: '「${_tasks[index].title}」将被删除。',
                          confirmLabel: '删除',
                          destructive: true,
                        )) {
                          await services.taskService.delete(_tasks[index].id);
                          await _load();
                        }
                      },
                      onOpenNote: _tasks[index].linkedNoteId == null
                          ? null
                          : () async {
                              widget.appState
                                ..setSection(AppSection.notes)
                                ..selectNote(_tasks[index].linkedNoteId);
                            },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _TaskFilter extends StatelessWidget {
  const _TaskFilter({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? palette.brandSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(AppTokens.radiusFull),
          border: Border.all(
            color: selected
                ? palette.brand.withValues(alpha: 0.35)
                : palette.border,
          ),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: selected ? palette.brandStrong : palette.textSecondary,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _TaskCard extends StatelessWidget {
  const _TaskCard({
    required this.task,
    required this.onToggle,
    required this.onDelete,
    this.onOpenNote,
  });

  final TaskItem task;
  final VoidCallback onToggle;
  final VoidCallback onDelete;
  final VoidCallback? onOpenNote;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final done = task.status == TaskStatus.done;
    final overdue = task.isOverdue;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusMD),
        border: Border.all(
          color: overdue
              ? palette.danger.withValues(alpha: 0.35)
              : palette.border,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(value: done, onChanged: (_) => onToggle()),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                    decoration: done ? TextDecoration.lineThrough : null,
                    color: done ? palette.textTertiary : palette.textPrimary,
                  ),
                ),
                if (task.detail != null && task.detail!.trim().isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    task.detail!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (task.dueAt != null)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.schedule_rounded,
                            size: 12,
                            color: overdue
                                ? palette.danger
                                : palette.textTertiary,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            Formats.dueLabel(task.dueAt),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: overdue
                                  ? palette.danger
                                  : palette.textTertiary,
                              fontSize: 10.5,
                            ),
                          ),
                        ],
                      ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: _priorityColor(
                          task.priority,
                          palette,
                        ).withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        switch (task.priority) {
                          TaskPriority.high => '高优先级',
                          TaskPriority.low => '低',
                          _ => '普通',
                        },
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 9,
                          color: _priorityColor(task.priority, palette),
                        ),
                      ),
                    ),
                    if (task.linkedNoteId != null)
                      InkWell(
                        onTap: onOpenNote,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.description_outlined,
                              size: 12,
                              color: palette.textTertiary,
                            ),
                            const SizedBox(width: 2),
                            Text(
                              '来源笔记',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: palette.brandStrong,
                                fontSize: 10,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: context.tr('删除'),
            onPressed: onDelete,
            icon: Icon(
              Icons.delete_outline_rounded,
              size: 16,
              color: palette.textTertiary,
            ),
          ),
        ],
      ),
    );
  }

  Color _priorityColor(TaskPriority priority, AppPalette palette) =>
      switch (priority) {
        TaskPriority.high => palette.danger,
        TaskPriority.low => palette.textTertiary,
        _ => palette.info,
      };
}

class _TaskDraft {
  const _TaskDraft({
    required this.title,
    this.detail,
    this.dueAt,
    this.priority = TaskPriority.normal,
  });
  final String title;
  final String? detail;
  final DateTime? dueAt;
  final TaskPriority priority;
}

class _TaskEditorDialog extends StatefulWidget {
  const _TaskEditorDialog();

  @override
  State<_TaskEditorDialog> createState() => _TaskEditorDialogState();
}

class _TaskEditorDialogState extends State<_TaskEditorDialog> {
  final TextEditingController _title = TextEditingController();
  final TextEditingController _detail = TextEditingController();
  DateTime? _dueAt;
  TaskPriority _priority = TaskPriority.normal;

  @override
  void dispose() {
    _title.dispose();
    _detail.dispose();
    super.dispose();
  }

  Future<void> _pickDue() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _dueAt ?? now.add(const Duration(days: 1)),
      firstDate: now.subtract(const Duration(days: 365)),
      lastDate: now.add(const Duration(days: 3650)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(
        _dueAt ?? now.add(const Duration(hours: 1)),
      ),
    );
    setState(() {
      _dueAt = DateTime(
        date.year,
        date.month,
        date.day,
        time?.hour ?? 9,
        time?.minute ?? 0,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppDialog(
      title: '新建任务',
      maxWidth: 480,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _title,
            autofocus: true,
            decoration: InputDecoration(hintText: context.tr('任务标题')),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _detail,
            maxLines: 3,
            decoration: InputDecoration(hintText: context.tr('详情（可选）')),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: _pickDue,
                icon: const Icon(Icons.schedule_rounded, size: 16),
                label: Text(
                  _dueAt == null ? '设置截止时间' : Formats.dateTime(_dueAt),
                ),
              ),
              const Spacer(),
              if (_dueAt != null)
                IconButton(
                  onPressed: () => setState(() => _dueAt = null),
                  icon: const Icon(Icons.close_rounded, size: 16),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text('优先级', style: Theme.of(context).textTheme.labelMedium),
              const SizedBox(width: 12),
              for (final priority in TaskPriority.values)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(switch (priority) {
                      TaskPriority.high => '高',
                      TaskPriority.normal => '普通',
                      TaskPriority.low => '低',
                    }),
                    selected: _priority == priority,
                    onSelected: (_) => setState(() => _priority = priority),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '保存后会尽量同步到系统提醒/日历；也可以在设置中关闭。',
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
        FilledButton(
          onPressed: () {
            if (_title.text.trim().isEmpty) return;
            Navigator.of(context).pop(
              _TaskDraft(
                title: _title.text.trim(),
                detail: _detail.text.trim().isEmpty
                    ? null
                    : _detail.text.trim(),
                dueAt: _dueAt,
                priority: _priority,
              ),
            );
          },
          child: const Text('创建'),
        ),
      ],
    );
  }
}
