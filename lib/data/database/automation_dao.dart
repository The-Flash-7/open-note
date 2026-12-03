// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:sqflite/sqflite.dart';

import '../../core/json.dart';
import '../../domain/automation.dart';
import 'app_database.dart';

class AutomationDao {
  AutomationDao(this._app);

  final AppDatabase _app;
  Database get _db => _app.db;

  Future<void> upsert(Automation automation) async {
    await _db.insert(
      'automations',
      automation.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Automation?> get(String id) async {
    final rows = await _db.query(
      'automations',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : Automation.fromMap(rows.first);
  }

  Future<List<Automation>> list({bool includeDisabled = true}) async {
    final rows = await _db.query(
      'automations',
      where: includeDisabled ? null : 'enabled = 1',
      orderBy:
          'enabled DESC, next_run_at IS NULL, next_run_at ASC, created_at DESC',
    );
    return rows.map(Automation.fromMap).toList();
  }

  Future<List<Automation>> due(DateTime now) async {
    final rows = await _db.query(
      'automations',
      where:
          "enabled = 1 AND next_run_at IS NOT NULL AND next_run_at <= ? AND status != 'running'",
      whereArgs: [now.millisecondsSinceEpoch],
      orderBy: 'next_run_at ASC',
      limit: 20,
    );
    return rows.map(Automation.fromMap).toList();
  }

  Future<void> setNextRun(
    String id, {
    DateTime? nextRunAt,
    AutomationStatus? status,
    String? error,
    DateTime? lastRunAt,
    int? runCount,
  }) async {
    await _db.update(
      'automations',
      {
        'next_run_at': nextRunAt?.millisecondsSinceEpoch,
        if (status != null) 'status': status.name,
        if (error != null) 'last_error': error,
        if (lastRunAt != null) 'last_run_at': lastRunAt.millisecondsSinceEpoch,
        if (runCount != null) 'run_count': runCount,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> delete(String id) async {
    await _db.transaction((txn) async {
      await txn.delete(
        'automation_runs',
        where: 'automation_id = ?',
        whereArgs: [id],
      );
      await txn.delete('automations', where: 'id = ?', whereArgs: [id]);
    });
  }

  /// Clears the `running` flag left behind when the app quit mid-run.
  ///
  /// `due()` skips automations marked running so a slow job is not started
  /// twice; without this reset, a crash during a run would silently disable
  /// that automation forever.
  Future<void> recoverInterruptedRuns() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.transaction((txn) async {
      await txn.update(
        'automations',
        {'status': AutomationStatus.idle.name, 'updated_at': now},
        where: "status = 'running'",
      );
      await txn.update(
        'automation_runs',
        {
          'finished_at': now,
          'status': AutomationStatus.failed.name,
          'error': '应用退出，本次运行被中断',
        },
        where: 'finished_at IS NULL',
      );
    });
  }

  Future<void> recordRun(AutomationRun run) async {
    await _db.insert(
      'automation_runs',
      run.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<AutomationRun>> runs(
    String automationId, {
    int limit = 20,
  }) async {
    final rows = await _db.query(
      'automation_runs',
      where: 'automation_id = ?',
      whereArgs: [automationId],
      orderBy: 'started_at DESC',
      limit: limit,
    );
    return rows
        .map(
          (row) => AutomationRun(
            id: (row['id'] ?? '').toString(),
            automationId: (row['automation_id'] ?? '').toString(),
            startedAt: _date(row['started_at']),
            finishedAt: _date(row['finished_at']),
            status: AutomationStatus.values.firstWhere(
              (s) => s.name == row['status'],
              orElse: () => AutomationStatus.idle,
            ),
            log: (row['log'] ?? '').toString(),
            error: row['error'] as String?,
          ),
        )
        .toList();
  }

  static DateTime? _date(Object? value) {
    final millis = Json.asInt(value);
    return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
  }
}
