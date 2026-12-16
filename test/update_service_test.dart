// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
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

    test('selects the Windows installer from a self-hosted feed', () {
      final parsed = AppRelease.fromFeed({
        'version': '9.9.9',
        'page_url': 'https://opennote.zsdn.net/',
        'downloads': {
          'windows_x86_64': {
            'file': 'OpenNote-v9.9.9-windows_x86_64_setup.exe',
            'url':
                'https://opennote.zsdn.net/pkg/win/OpenNote-v9.9.9-windows_x86_64_setup.exe',
            'size': 123456,
            'sha256': 'a' * 64,
          },
        },
      }, platformKey: 'windows_x86_64');
      expect(parsed.assetName, 'OpenNote-v9.9.9-windows_x86_64_setup.exe');
      expect(parsed.hasInstaller, isTrue);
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
          feedUri: Uri.parse('http://127.0.0.1:1/latest.json'),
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
        feedUri: Uri.parse(
          'http://${server.address.host}:${server.port}/latest.json',
        ),
        assetExtension: 'dmg',
        assetKeywords: const ['mac', 'arm64'],
        downloadsDirectory: () async => temp,
        installerOpener: (path) async => openedPath = path,
      );
      final result = await service.check();
      expect(result.usedFallback, isTrue);
      final release = result.release;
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

  group('mirror fallback', () {
    late HttpServer mirror;
    late Directory temp;
    late Uint8List installer;

    Future<void> serve(HttpRequest request) async {
      final path = request.uri.path;
      if (path.endsWith('/releases')) {
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode([
            {
              'tag_name': 'v9.9.9',
              'name': 'OpenNote 9.9.9',
              'body': '',
              'html_url': 'https://github.com/x/y/releases/tag/v9.9.9',
              'published_at': '2026-12-02T10:00:00Z',
              'assets': [
                {
                  'name': 'OpenNote-v9.9.9-mac_arm64.dmg',
                  'browser_download_url':
                      'http://${mirror.address.host}:${mirror.port}/download/installer.dmg',
                  'size': installer.length,
                  'digest': 'sha256:${sha256.convert(installer)}',
                },
              ],
            },
          ]),
        );
        await request.response.close();
        return;
      }
      if (path.contains('installer.dmg')) {
        final range = request.headers.value('range');
        final start = range == null
            ? 0
            : int.tryParse(
                    RegExp(r'bytes=(\d+)-').firstMatch(range)?.group(1) ?? '',
                  ) ??
                  0;
        final body = installer.sublist(start);
        request.response.statusCode = start > 0
            ? HttpStatus.partialContent
            : HttpStatus.ok;
        if (start > 0) {
          request.response.headers.set(
            'content-range',
            'bytes $start-${installer.length - 1}/${installer.length}',
          );
        }
        request.response.headers.contentType = ContentType(
          'application',
          'octet-stream',
        );
        request.response.headers.contentLength = body.length;
        request.response.add(body);
        await request.response.close();
        return;
      }
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    }

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('opennote-mirror-test-');
      installer = Uint8List(1024 * 1024 + 11);
      for (var index = 0; index < installer.length; index++) {
        installer[index] = (index * 7) % 251;
      }
      mirror = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      mirror.listen(serve);
    });

    tearDown(() async {
      await mirror.close(force: true);
      await temp.delete(recursive: true);
    });

    UpdateService build(String mirrorPrefix) => UpdateService(
      dio: Dio(BaseOptions(connectTimeout: const Duration(seconds: 2))),
      releasesUri: Uri.parse('http://127.0.0.1:1/releases'),
      feedUri: Uri.parse('http://127.0.0.1:1/latest.json'),
      releaseMirrors: [mirrorPrefix],
      downloadMirrors: [mirrorPrefix],
      assetExtension: 'dmg',
      assetKeywords: const ['mac', 'arm64'],
      downloadsDirectory: () async => temp,
    );

    test(
      'checks releases through a mirror when GitHub is unreachable',
      () async {
        final service = build('http://${mirror.address.host}:${mirror.port}/');
        final release = await service.checkForUpdate();
        expect(release, isNotNull);
        expect(release!.version, '9.9.9');
        expect(release.assetDigest.length, 64);
      },
    );

    test('resumes a partial installer instead of restarting', () async {
      final service = build('http://${mirror.address.host}:${mirror.port}/');
      final release = await service.checkForUpdate();
      final partial = File('${temp.path}/${release!.assetName}.part');
      await partial.writeAsBytes(installer.sublist(0, 300 * 1024));

      final path = await service.download(release);
      expect(await File(path).length(), installer.length);
      expect(await File(path).readAsBytes(), installer);
    });

    test('rejects an installer whose SHA-256 does not match', () async {
      final service = build('http://${mirror.address.host}:${mirror.port}/');
      final release = await service.checkForUpdate();
      final tampered = AppRelease(
        version: release!.version,
        name: release.name,
        notes: release.notes,
        htmlUrl: release.htmlUrl,
        publishedAt: release.publishedAt,
        assetName: release.assetName,
        downloadUrl: release.downloadUrl,
        assetSize: release.assetSize,
        assetDigest: 'a' * 64,
      );
      await expectLater(
        service.download(tampered),
        throwsA(
          isA<UpdateException>().having(
            (error) => error.message,
            'message',
            '安装包校验失败',
          ),
        ),
      );
      expect(
        await File('${temp.path}/${tampered.assetName}').exists(),
        isFalse,
      );
    });
  });

  group('self-hosted update feed', () {
    test('reads release, per-platform installer, and announcements', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        if (request.uri.path == '/latest.json') {
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'schema': 1,
              'release': {
                'version': '9.9.9',
                'name': 'OpenNote 9.9.9',
                'notes': '- 从自建更新服务更新',
                'published_at': '2026-12-15T08:00:00Z',
                'page_url': 'https://opennote.zsdn.net/releases/9.9.9',
                'downloads': {
                  'macos_arm64': {
                    'file': 'OpenNote-v9.9.9-mac_arm64.dmg',
                    'url':
                        'https://opennote.zsdn.net/releases/OpenNote-v9.9.9-mac_arm64.dmg',
                    'size': 123456,
                    'sha256': 'a' * 64,
                  },
                },
              },
              'announcements': [
                {
                  'id': 'notice-1',
                  'version': '3.3.1',
                  'title': 'OpenNote 3.3.1 更新说明',
                  'body': '**感谢使用 OpenNote。**',
                  'published_at': '2026-12-15T08:00:00Z',
                  'expires_at': '2027-01-15T08:00:00Z',
                },
                {
                  'version': '3.3.0',
                  'title': '只用版本作为标识',
                  'body': '没有 id 的旧式公告',
                },
                {'title': '没有标识或版本', 'body': '必须被忽略'},
              ],
            }),
          );
          await request.response.close();
          return;
        }
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      });

      final service = UpdateService(
        feedUri: Uri.parse(
          'http://${server.address.host}:${server.port}/latest.json',
        ),
        releasesUri: Uri.parse('http://127.0.0.1:1/releases'),
        feedPlatformKey: 'macos_arm64',
      );
      final result = await service.check();
      expect(result.usedFallback, isFalse);
      final release = result.release!;
      expect(release.version, '9.9.9');
      expect(release.assetName, 'OpenNote-v9.9.9-mac_arm64.dmg');
      expect(
        release.downloadUrl,
        'https://opennote.zsdn.net/releases/OpenNote-v9.9.9-mac_arm64.dmg',
      );
      expect(release.assetSize, 123456);
      expect(release.assetDigest, 'a' * 64);
      expect(release.htmlUrl, 'https://opennote.zsdn.net/releases/9.9.9');
      expect(result.announcements, hasLength(2));
      expect(result.announcements.first.identity, 'notice-1');
      expect(result.announcements.first.acknowledgementKey, 'notice-1@3.3.1');
      expect(result.announcements.last.identity, '3.3.0');
      expect(result.announcements.last.acknowledgementKey, '3.3.0');

      // The announcement-only path reads the same feed without needing a
      // version check.
      final announcements = await service.checkAnnouncements();
      expect(announcements, hasLength(2));
      expect(announcements.first.identity, 'notice-1');
    });

    test('a feed asset without size or SHA-256 is not offered', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'schema': 1,
            'release': {
              'version': '9.9.9',
              'page_url': 'https://opennote.zsdn.net/releases/9.9.9',
              'downloads': {
                'macos_arm64': {
                  'file': 'OpenNote-v9.9.9-mac_arm64.dmg',
                  'url':
                      'https://opennote.zsdn.net/pkg/mac/arm64/OpenNote-v9.9.9-mac_arm64.dmg',
                  'size': 0,
                  'sha256': '',
                },
              },
            },
          }),
        );
        await request.response.close();
      });
      final service = UpdateService(
        feedUri: Uri.parse(
          'http://${server.address.host}:${server.port}/latest.json',
        ),
        releasesUri: Uri.parse('http://127.0.0.1:1/releases'),
        feedPlatformKey: 'macos_arm64',
      );
      final result = await service.check();
      expect(result.release?.version, '9.9.9');
      expect(result.release?.hasInstaller, isFalse);
      expect(
        result.release?.htmlUrl,
        'https://opennote.zsdn.net/releases/9.9.9',
      );
    });

    test(
      'a configured feed is authoritative even when GitHub has newer data',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((request) async {
          if (request.uri.path == '/latest.json') {
            request.response.headers.contentType = ContentType.json;
            request.response.write(
              jsonEncode({
                'schema': 1,
                'release': {
                  'version': '0.0.1',
                  'downloads': <String, Object?>{},
                },
                'announcements': [
                  {'id': 'only-announcement', 'title': '只发公告', 'body': '继续工作'},
                ],
              }),
            );
          } else {
            request.response.headers.contentType = ContentType.json;
            request.response.write(
              jsonEncode([
                {
                  'tag_name': 'v9.9.9',
                  'name': 'GitHub 9.9.9',
                  'body': '',
                  'html_url': 'https://github.com/x/y/releases/tag/v9.9.9',
                  'published_at': '2026-12-15T08:00:00Z',
                  'assets': <Object?>[],
                },
              ]),
            );
          }
          await request.response.close();
        });
        final service = UpdateService(
          feedUri: Uri.parse(
            'http://${server.address.host}:${server.port}/latest.json',
          ),
          releasesUri: Uri.parse(
            'http://${server.address.host}:${server.port}/releases',
          ),
          feedPlatformKey: 'macos_arm64',
        );
        final result = await service.check();
        expect(result.usedFallback, isFalse);
        expect(result.release, isNull);
        expect(result.announcements.single.identity, 'only-announcement');
      },
    );

    test('malformed JSON falls back to GitHub Releases', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        if (request.uri.path == '/latest.json') {
          request.response.headers.contentType = ContentType.json;
          request.response.write('{test:"测试"}');
        } else if (request.uri.path == '/releases') {
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode([
              {
                'tag_name': 'v9.9.9',
                'name': 'OpenNote 9.9.9',
                'body': '',
                'html_url': 'https://github.com/x/y/releases/tag/v9.9.9',
                'published_at': '2026-12-15T08:00:00Z',
                'draft': false,
                'prerelease': false,
                'assets': <Object?>[],
              },
            ]),
          );
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });
      final service = UpdateService(
        feedUri: Uri.parse(
          'http://${server.address.host}:${server.port}/latest.json',
        ),
        releasesUri: Uri.parse(
          'http://${server.address.host}:${server.port}/releases',
        ),
        feedPlatformKey: 'macos_arm64',
      );
      final result = await service.check();
      expect(result.usedFallback, isTrue);
      expect(result.release?.version, '9.9.9');
      expect(result.announcements, isEmpty);
    });
  });
}
