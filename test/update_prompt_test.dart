// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/app/update_controller.dart';
import 'package:open_note/core/security/secret_vault.dart';
import 'package:open_note/data/database/app_database.dart';
import 'package:open_note/data/database/settings_dao.dart';
import 'package:open_note/domain/app_release.dart';
import 'package:open_note/services/settings_store.dart';
import 'package:open_note/services/update_service.dart';
import 'package:open_note/ui/components/update_prompt.dart';
import 'package:open_note/ui/theme/app_theme.dart';

void main() {
  late Directory temp;
  late AppDatabase database;
  late SettingsStore settings;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('opennote_update_prompt_');
    database = await AppDatabase.open(overridePath: temp.path);
    settings = SettingsStore(
      dao: SettingsDao(database),
      vault: SecretVault(temp),
    );
  });

  tearDown(() async {
    await database.close();
    await temp.delete(recursive: true);
  });

  test(
    'a found release opens the prompt, and later keeps the pending dot',
    () async {
      final controller = UpdateController(
        service: _FakeUpdateService(_release),
        settings: settings,
      );
      expect(controller.showUpdatePrompt, isFalse);

      await controller.checkForUpdate();
      expect(controller.state, UpdateState.available);
      expect(controller.hasPendingUpdate, isTrue);
      expect(controller.showUpdatePrompt, isTrue);

      controller.dismissUpdatePrompt();
      expect(controller.showUpdatePrompt, isFalse);
      expect(controller.hasPendingUpdate, isTrue);
      expect(controller.release, isNotNull);

      // An explicit check is a new chance to surface the update.
      await controller.checkForUpdate();
      expect(controller.showUpdatePrompt, isTrue);
      controller.dispose();
    },
  );

  testWidgets('the floating card shows the release and its actions', (
    tester,
  ) async {
    final controller = UpdateController(
      service: _FakeUpdateService(_release),
      settings: settings,
    );
    await controller.checkForUpdate();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        locale: const Locale('zh'),
        supportedLocales: const [Locale('zh'), Locale('en')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 380,
              child: UpdatePromptCard(updates: controller),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('发现新版本'), findsOneWidget);
    expect(find.text('v3.2.0'), findsOneWidget);
    expect(find.text('更新内容'), findsOneWidget);
    expect(find.text('下载并安装'), findsOneWidget);
    expect(find.text('稍后'), findsOneWidget);
    controller.dispose();
  });
}

final _release = AppRelease(
  version: '3.2.0',
  name: 'OpenNote 3.2.0',
  notes: '- 更清楚地看到新版本\n- 下载前先确认安装包大小',
  htmlUrl: 'https://github.com/The-Flash-7/open-note/releases/tag/v3.2.0',
  publishedAt: DateTime.utc(2026, 12, 2),
  assetName: 'OpenNote-v3.2.0-mac_arm64.dmg',
  downloadUrl: 'https://example.test/OpenNote-v3.2.0-mac_arm64.dmg',
  assetSize: 12 * 1024 * 1024,
);

class _FakeUpdateService extends UpdateService {
  _FakeUpdateService(this.release)
    : super(releasesUri: Uri.parse('https://example.test/releases'));

  final AppRelease release;

  @override
  Future<AppRelease?> checkForUpdate() async => release;
}
