// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:open_note/core/platform_info.dart';
import 'package:open_note/services/desktop/auto_start_service.dart';

void main() {
  late Directory home;

  setUp(() async {
    home = await Directory.systemTemp.createTemp('opennote_startup_');
  });

  tearDown(() async {
    if (await home.exists()) await home.delete(recursive: true);
  });

  test('macOS writes a LaunchAgent that launches with --hidden', () async {
    const exe = '/Applications/OpenNote.app/Contents/MacOS/OpenNote';
    final service = AutoStartService(
      platform: PlatformKind.macos,
      executablePath: exe,
      homeDirectory: home.path,
    );

    expect(await service.apply(true), isTrue);
    final plist = File(
      p.join(
        home.path,
        'Library',
        'LaunchAgents',
        'net.zsdn.opennote.autostart.plist',
      ),
    );
    expect(await plist.exists(), isTrue);
    final content = await plist.readAsString();
    expect(content, contains('<string>net.zsdn.opennote.autostart</string>'));
    expect(content, contains('<string>$exe</string>'));
    expect(content, contains('<string>--hidden</string>'));
    expect(content, contains('<key>RunAtLoad</key>'));
    expect(await service.isRegistered(), isTrue);

    expect(await service.apply(false), isTrue);
    expect(await plist.exists(), isFalse);
  });

  test('macOS skips a translocated app bundle', () async {
    final service = AutoStartService(
      platform: PlatformKind.macos,
      executablePath:
          '/private/var/folders/x/AppTranslocation/OpenNote.app/Contents/MacOS/OpenNote',
      homeDirectory: home.path,
    );
    expect(await service.apply(true), isFalse);
    expect(await service.isRegistered(), isFalse);
  });

  test('Linux writes an XDG autostart entry with --hidden', () async {
    const exe = '/opt/OpenNote/open_note';
    final service = AutoStartService(
      platform: PlatformKind.linux,
      executablePath: exe,
      homeDirectory: home.path,
      configHome: p.join(home.path, '.config'),
    );

    expect(await service.apply(true), isTrue);
    final desktop = File(
      p.join(home.path, '.config', 'autostart', 'opennote.desktop'),
    );
    expect(await desktop.exists(), isTrue);
    final content = await desktop.readAsString();
    expect(content, contains('Exec="$exe" --hidden'));
    expect(content, contains('X-GNOME-Autostart-enabled=true'));
    expect(await service.isRegistered(), isTrue);

    expect(await service.apply(false), isTrue);
    expect(await desktop.exists(), isFalse);
  });

  test('Windows writes the current-user Run value with --hidden', () async {
    final calls = <List<String>>[];
    final service = AutoStartService(
      platform: PlatformKind.windows,
      executablePath: r'C:\Program Files\OpenNote\OpenNote.exe',
      homeDirectory: home.path,
      runProcess: (executable, arguments) async {
        calls.add([executable, ...arguments]);
        return ProcessResult(calls.length, 0, '', '');
      },
    );

    expect(await service.apply(true), isTrue);
    expect(calls, hasLength(2));
    expect(calls.first[1], 'query');
    final add = calls.last;
    expect(add.first, 'reg');
    expect(add[1], 'add');
    expect(add[2], r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run');
    expect(add, contains('OpenNote'));
    expect(add, contains(r'"C:\Program Files\OpenNote\OpenNote.exe" --hidden'));
  });
}
