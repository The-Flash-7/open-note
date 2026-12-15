// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:ffi';
import 'dart:io';

/// The user-visible release identity.
///
/// Flutter does not expose the pubspec version at runtime without another
/// plugin, so this is the single place to update it. Keep it in sync with
/// `pubspec.yaml` (currently 3.3.0+69). `test/app_info_test.dart` fails when
/// the two drift, so a release bump cannot leave the in-app About page stale.
class AppInfo {
  AppInfo._();

  static const String version = '3.3.0';
  static const int build = 69;
  static const String label = 'OpenNote $version';

  /// Self-hosted update feed. GitHub Releases stays available as fallback.
  static const String updateFeedUrl = 'https://opennote.zsdn.net/latest.json';

  /// Installer suffix published in GitHub Releases for this platform.
  static String get updateAssetExtension {
    if (Platform.isMacOS) return 'dmg';
    if (Platform.isWindows) return 'exe';
    if (Platform.isLinux) return 'deb';
    return 'dmg';
  }

  /// Key used inside `latest.json → release.downloads`.
  static String get updateFeedKey {
    final abi = Abi.current().toString();
    final arm64 = abi.contains('arm64') || abi.contains('aarch64');
    if (Platform.isMacOS) return arm64 ? 'macos_arm64' : 'macos_x86_64';
    if (Platform.isWindows) return 'windows_x86_64';
    if (Platform.isLinux) return arm64 ? 'linux_arm64' : 'linux_x86_64';
    return 'macos_arm64';
  }

  /// Keywords used to pick the installer matching the CPU architecture.
  static List<String> get updateAssetKeywords {
    final abi = Abi.current().toString();
    final arm64 = abi.contains('arm64') || abi.contains('aarch64');
    if (Platform.isMacOS) return ['mac', arm64 ? 'arm64' : 'x86_64'];
    if (Platform.isWindows) return ['windows', 'x86_64'];
    if (Platform.isLinux) return ['linux', arm64 ? 'arm64' : 'x86_64'];
    return const [];
  }
}
