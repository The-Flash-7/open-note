// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/app/update_controller.dart';
import 'package:open_note/core/security/secret_vault.dart';
import 'package:open_note/data/database/app_database.dart';
import 'package:open_note/data/database/settings_dao.dart';
import 'package:open_note/domain/app_announcement.dart';
import 'package:open_note/domain/app_release.dart';
import 'package:open_note/domain/update_feed.dart';
import 'package:open_note/services/settings_store.dart';
import 'package:open_note/services/update_service.dart';
import 'package:open_note/ui/components/announcement_prompt.dart';
import 'package:open_note/ui/components/prompt_button_label.dart';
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
        service: _FakeUpdateService(release: _release),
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
      service: _FakeUpdateService(release: _release),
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
    expect(find.byType(PromptButtonLabel), findsNWidgets(3));
    controller.dispose();
  });

  test(
    'launch announcements do not depend on the automatic update switch',
    () async {
      await settings.patch((s) => s.copyWith(autoCheckUpdate: false));
      final service = _FakeUpdateService(
        release: _release,
        announcements: [_announcement('notice-1', '3.3.1')],
      );
      final controller = UpdateController(service: service, settings: settings);
      await controller.checkOnLaunch();

      expect(service.updateChecks, 0);
      expect(service.announcementChecks, 1);
      expect(controller.release, isNull);
      expect(controller.state, UpdateState.idle);
      expect(controller.showUpdatePrompt, isFalse);
      expect(controller.currentAnnouncement?.identity, 'notice-1');
      controller.dispose();
    },
  );

  test(
    'launch with automatic updates on fetches both in one request',
    () async {
      final service = _FakeUpdateService(
        release: _release,
        announcements: [_announcement('notice-1', '3.3.1')],
      );
      final controller = UpdateController(service: service, settings: settings);
      await controller.checkOnLaunch();

      expect(service.updateChecks, 1);
      expect(service.announcementChecks, 0);
      expect(controller.release, isNotNull);
      expect(controller.currentAnnouncement?.identity, 'notice-1');
      controller.dispose();
    },
  );

  test('acknowledging is per id+version and muting is per id', () async {
    final acknowledged = _announcement('notice-1', '3.3.1');
    final first = UpdateController(
      service: _FakeUpdateService(announcements: [acknowledged]),
      settings: settings,
    );
    await first.checkForUpdate();
    expect(first.currentAnnouncement?.identity, 'notice-1');

    final replay = UpdateController(
      service: _FakeUpdateService(announcements: [acknowledged]),
      settings: settings,
    );
    await first.acknowledgeAnnouncement();
    expect(settings.settings.acknowledgedAnnouncements, ['notice-1@3.3.1']);
    await replay.checkForUpdate();
    expect(replay.currentAnnouncement, isNull);
    first.dispose();

    // The same id with a new feed version is a new notice.
    final revised = _announcement('notice-1', '3.3.2');
    final second = UpdateController(
      service: _FakeUpdateService(announcements: [revised]),
      settings: settings,
    );
    await second.checkForUpdate();
    expect(second.currentAnnouncement?.identity, 'notice-1');
    await second.muteAnnouncement();
    expect(second.currentAnnouncement, isNull);
    expect(settings.settings.mutedAnnouncements, ['notice-1']);
    second.dispose();

    // Muting persists across later versions of the same announcement.
    final third = UpdateController(
      service: _FakeUpdateService(
        announcements: [_announcement('notice-1', '3.3.3')],
      ),
      settings: settings,
    );
    await third.checkForUpdate();
    expect(third.currentAnnouncement, isNull);
    third.dispose();
    replay.dispose();
  });

  test('expired and anonymous announcements never surface', () async {
    final expired = AppAnnouncement(
      identity: 'old',
      id: 'old',
      version: '3.3.1',
      title: '过期的公告',
      body: '不应该出现',
      expiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
    );
    final noIdentity = AppAnnouncement.tryParse({
      'title': '没有标识',
      'body': '也没有版本',
    });
    expect(noIdentity, isNull);
    final controller = UpdateController(
      service: _FakeUpdateService(announcements: [expired]),
      settings: settings,
    );
    await controller.checkForUpdate();
    expect(controller.currentAnnouncement, isNull);
    controller.dispose();
  });

  testWidgets('a long announcement scrolls inside the card', (tester) async {
    final longBody = List.generate(
      40,
      (index) => '- 第 $index 行，确认长公告可以滚动查看。',
    ).join('\n');
    final controller = UpdateController(
      service: _FakeUpdateService(
        announcements: [
          AppAnnouncement(
            identity: 'long-notice',
            id: 'long-notice',
            version: '3.3.1',
            title: '长公告',
            body: longBody,
            publishedAt: DateTime.utc(2026, 12, 16),
          ),
        ],
      ),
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
              child: AnnouncementPromptCard(updates: controller),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final scrollView = find.byType(SingleChildScrollView);
    expect(scrollView, findsOneWidget);
    final scrollbar = tester.widget<Scrollbar>(find.byType(Scrollbar));
    expect(scrollbar.thumbVisibility, isTrue);
    final scrollable = tester.state<ScrollableState>(
      find.descendant(of: scrollView, matching: find.byType(Scrollable)).first,
    );
    expect(scrollable.position.maxScrollExtent, greaterThan(0));

    // Desktop wheel input must reach the inner scrollable even though the
    // card sits above the workspace in the shell's overlay stack.
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    pointer.hover(tester.getCenter(scrollView));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 100)));
    await tester.pumpAndSettle();
    expect(scrollable.position.pixels, greaterThan(0));
    controller.dispose();
  });

  testWidgets('the announcement card offers both acknowledgement choices', (
    tester,
  ) async {
    final controller = UpdateController(
      service: _FakeUpdateService(
        announcements: [_announcement('notice-1', '3.3.1')],
      ),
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
              child: AnnouncementPromptCard(updates: controller),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('公告'), findsOneWidget);
    expect(find.text('OpenNote 3.3.1 更新说明'), findsOneWidget);
    expect(find.text('知道了'), findsOneWidget);
    expect(find.text('不再提醒'), findsOneWidget);
    expect(find.text('来自 OpenNote 更新服务'), findsNothing);
    expect(find.byType(PromptButtonLabel), findsNWidgets(2));
    controller.dispose();
  });
}

AppAnnouncement _announcement(String id, String version) => AppAnnouncement(
  identity: id,
  id: id,
  version: version,
  title: 'OpenNote $version 更新说明',
  body: '**感谢使用 OpenNote。** 这是一条用于测试的公告。',
  publishedAt: DateTime.utc(2026, 12, 15),
);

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
  _FakeUpdateService({this.release, this.announcements = const []})
    : super(releasesUri: Uri.parse('https://example.test/releases'));

  final AppRelease? release;
  final List<AppAnnouncement> announcements;
  int updateChecks = 0;
  int announcementChecks = 0;

  @override
  Future<UpdateCheckResult> check() async {
    updateChecks++;
    return UpdateCheckResult(release: release, announcements: announcements);
  }

  @override
  Future<List<AppAnnouncement>> checkAnnouncements() async {
    announcementChecks++;
    return announcements;
  }
}
