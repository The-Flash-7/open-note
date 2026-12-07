// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/domain/app_release.dart';
import 'package:open_note/services/update_service.dart';

void main() {
  group('version comparison', () {
    test('compares numeric components, not strings', () {
      expect(UpdateService.isNewerVersion('3.10.0', '3.9.9'), isTrue);
      expect(UpdateService.isNewerVersion('3.1', '3.1.0'), isFalse);
      expect(UpdateService.isNewerVersion('v3.1.1', '3.1.0'), isTrue);
      expect(UpdateService.isNewerVersion('2.0.0', '3.0.27'), isFalse);
      expect(UpdateService.isNewerVersion('latest', '3.1.0'), isFalse);
    });

    test('strips a build suffix before comparing', () {
      expect(UpdateService.isNewerVersion('3.2.0+31', '3.1.0+29'), isTrue);
      expect(AppRelease.normalizeVersion('v3.1.0+29'), '3.1.0');
    });
  });

  group('release asset selection', () {
    Map<String, Object?> release(List<Map<String, Object?>> assets) => {
      'tag_name': 'v9.9.9',
      'name': 'OpenNote 9.9.9',
      'body': '- 新版本',
      'html_url':
          'https://github.com/The-Flash-7/open-note/releases/tag/v9.9.9',
      'published_at': '2026-12-02T10:00:00Z',
      'assets': assets,
    };

    Map<String, Object?> asset(String name) => {
      'name': name,
      'browser_download_url': 'https://example.test/$name',
      'size': 1234,
    };

    test('picks the arm64 dmg out of several installers', () {
      final parsed = AppRelease.fromGitHub(
        release([
          asset('OpenNote-v9.9.9-mac_x86_64.dmg'),
          asset('OpenNote-v9.9.9-mac_arm64.dmg'),
          asset('OpenNote-v9.9.9-windows_x86_64_desktop.exe'),
        ]),
        assetExtension: 'dmg',
        assetKeywords: const ['mac', 'arm64'],
      );
      expect(parsed.assetName, 'OpenNote-v9.9.9-mac_arm64.dmg');
      expect(parsed.hasInstaller, isTrue);
    });

    test('picks the Windows x64 setup installer', () {
      final parsed = AppRelease.fromGitHub(
        release([
          asset('OpenNote-v9.9.9-mac_arm64.dmg'),
          asset('OpenNote-v9.9.9-linux_amd64.deb'),
          asset('OpenNote-v9.9.9-windows_x86_64_setup.exe'),
        ]),
        assetExtension: 'exe',
        assetKeywords: const ['windows', 'x86_64'],
      );
      expect(parsed.assetName, 'OpenNote-v9.9.9-windows_x86_64_setup.exe');
      expect(parsed.hasInstaller, isTrue);
    });

    test('matches linux amd64 as x86_64', () {
      final parsed = AppRelease.fromGitHub(
        release([
          asset('OpenNote-v9.9.9-linux_arm64.deb'),
          asset('OpenNote-v9.9.9-linux_amd64.deb'),
        ]),
        assetExtension: 'deb',
        assetKeywords: const ['linux', 'x86_64'],
      );
      expect(parsed.assetName, 'OpenNote-v9.9.9-linux_amd64.deb');
    });

    test('falls back to the release page when no installer matches', () {
      final parsed = AppRelease.fromGitHub(
        release([asset('OpenNote-v9.9.9-windows_x86_64_desktop.exe')]),
        assetExtension: 'dmg',
        assetKeywords: const ['mac', 'arm64'],
      );
      expect(parsed.hasInstaller, isFalse);
      expect(parsed.htmlUrl, contains('/releases/tag/v9.9.9'));
    });
  });

  group('network failures', () {
    test(
      'an unreachable GitHub feed reports a friendly network message',
      () async {
        final service = UpdateService(
          dio: Dio(
            BaseOptions(connectTimeout: const Duration(milliseconds: 500)),
          ),
          releasesUri: Uri.parse('http://127.0.0.1:1/releases'),
        );
        await expectLater(
          service.checkForUpdate(),
          throwsA(
            isA<UpdateException>()
                .having((error) => error.message, 'message', '暂时无法检查更新')
                .having(
                  (error) => error.toString(),
                  'detail',
                  contains('当前网络无法访问 GitHub'),
                ),
          ),
        );
      },
    );
  });

  group('GitHub release check and download', () {
    late HttpServer server;
    late Directory temp;
    late Uint8List installer;
    var openedPath = '';

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('opennote-update-test-');
      installer = Uint8List(1024 * 1024 + 37);
      for (var index = 0; index < installer.length; index++) {
        installer[index] = index % 251;
      }
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final path = request.uri.path;
        if (path == '/releases') {
          final body = jsonEncode([
            {
              'tag_name': 'v9.9.9',
              'name': 'OpenNote 9.9.9',
              'body': '- 修复若干问题',
              'html_url':
                  'https://github.com/The-Flash-7/open-note/releases/tag/v9.9.9',
              'published_at': '2026-12-02T10:00:00Z',
              'prerelease': false,
              'draft': false,
              'assets': [
                {
                  'name': 'OpenNote-v9.9.9-mac_arm64.dmg',
                  'browser_download_url':
                      'http://${server.address.host}:${server.port}/installer.dmg',
                  'size': installer.length,
                },
              ],
            },
          ]);
          request.response.headers.contentType = ContentType.json;
          request.response.write(body);
          await request.response.close();
          return;
        }
        if (path == '/installer.dmg') {
          request.response.headers.contentType = ContentType(
            'application',
            'octet-stream',
          );
          request.response.headers.contentLength = installer.length;
          request.response.add(installer);
          await request.response.close();
          return;
        }
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      await temp.delete(recursive: true);
    });

    test('finds a newer release and downloads its installer', () async {
      final service = UpdateService(
        releasesUri: Uri.parse(
          'http://${server.address.host}:${server.port}/releases',
        ),
        assetExtension: 'dmg',
        assetKeywords: const ['mac', 'arm64'],
        downloadsDirectory: () async => temp,
        installerOpener: (path) async => openedPath = path,
      );
      final release = await service.checkForUpdate();
      expect(release, isNotNull);
      expect(release!.version, '9.9.9');
      expect(release.hasInstaller, isTrue);

      final progress = <double>[];
      final path = await service.download(
        release,
        onProgress: (value, speed, received, total) => progress.add(value),
      );
      expect(File(path).existsSync(), isTrue);
      expect(await File(path).length(), installer.length);
      expect(progress, isNotEmpty);
      expect(progress.last, closeTo(1, 0.0001));

      await service.openInstaller(path);
      expect(openedPath, path);
    });
  });
}
