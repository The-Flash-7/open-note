// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/core/event_bus.dart';
import 'package:open_note/data/database/app_database.dart';
import 'package:open_note/data/database/task_dao.dart';
import 'package:open_note/domain/app_settings.dart';
import 'package:open_note/domain/task.dart';
import 'package:open_note/services/system_bridge.dart';
import 'package:open_note/services/task_service.dart';

void main() {
  _commitmentDedupeTests();
}

void _commitmentDedupeTests() {
  group('commitment to task', () {
    late Directory directory;
    late AppDatabase database;
    late TaskService service;
    late TaskDao dao;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('opennote_task_');
      database = await AppDatabase.open(overridePath: directory.path);
      dao = TaskDao(database);
      service = TaskService(
        dao: dao,
        system: SystemBridge(exportDirectory: directory),
        events: EventBus(),
        settings: () => const AppSettings(
          // No OS calendar/reminder writes in tests, no shelling out.
          notificationsEnabled: false,
          calendarProvider: 'none',
        ),
      );
    });

    tearDown(() async {
      await database.close();
      await directory.delete(recursive: true);
    });

    test(
      'an extracted commitment reuses the task the agent just made',
      () async {
        final at = DateTime(2026, 12, 4, 13, 31);
        final made = await service.create(
          title: '休息',
          detail: '30 分钟后提醒休息',
          dueAt: at,
          source: TaskSource.agent,
        );

        final creation = await service.createFromCommitment(
          kind: 'reminder',
          title: '休息',
          detail: '起身放松一下，休息片刻。',
          at: at,
        );

        expect(creation.created, isFalse);
        expect(creation.task.id, made.id);
        expect(
          await dao.list(status: TaskStatus.open, limit: 50),
          hasLength(1),
        );
      },
    );

    test('a different commitment still creates a new task', () async {
      await service.create(
        title: '休息',
        dueAt: DateTime(2026, 12, 4, 13, 31),
        source: TaskSource.agent,
      );
      final creation = await service.createFromCommitment(
        kind: 'todo',
        title: '给妈妈打电话',
        at: DateTime(2026, 12, 4, 20, 0),
      );
      expect(creation.created, isTrue);
      expect(await dao.list(status: TaskStatus.open, limit: 50), hasLength(2));
    });

    test('the instruction echoed into detail never reaches the task', () async {
      final creation = await service.createFromCommitment(
        kind: 'reminder',
        title: '休息',
        detail: '30 分钟后提醒休息，仅添加待办，不修改任何笔记。',
        at: DateTime(2026, 12, 4, 13, 31),
      );
      expect(creation.created, isTrue);
      final stored = await dao.get(creation.task.id);
      expect(stored!.detail, '30 分钟后提醒休息');
    });
  });
}
