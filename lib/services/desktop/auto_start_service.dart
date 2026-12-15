// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/logger.dart';
import '../../core/platform_info.dart';

typedef AutoStartProcessRunner =
    Future<ProcessResult> Function(String executable, List<String> arguments);

/// Registers OpenNote as a login/startup item so task reminders and
/// automations keep working while the window is closed.
///
/// The platform entries pass `--hidden`: at login the app starts in the tray
/// instead of flashing a window on screen. Each platform uses the mechanism the
/// OS already trusts for user-level startup:
///
/// * macOS: a LaunchAgent in `~/Library/LaunchAgents` with the app binary and
///   `--hidden`.
/// * Windows: the current user's `Run` registry value.
/// * Linux: an XDG autostart `.desktop` file.
///
/// Registration is deliberately idempotent and never touches running
/// processes. On macOS we only write/remove the plist; we do not `bootstrap`
/// the job, because bootstrapping a job whose process is the currently running
/// app would let launchd own (and terminate) this instance.
class AutoStartService {
  AutoStartService({
    PlatformKind? platform,
    String? executablePath,
    String? homeDirectory,
    String? configHome,
    AutoStartProcessRunner? runProcess,
  }) : _platform = platform ?? PlatformInfo.detect().kind,
       _executablePath = executablePath ?? Platform.resolvedExecutable,
       _homeDirectory =
           homeDirectory ??
           Platform.environment['HOME'] ??
           Platform.environment['USERPROFILE'] ??
           '',
       _configHome = configHome,
       _runProcess = runProcess ?? Process.run;

  static const _hiddenFlag = '--hidden';
  static const _launchAgentLabel = 'net.zsdn.opennote.autostart';
  static const _windowsRunKey =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const _windowsValueName = 'OpenNote';
  static const _linuxFileName = 'opennote.desktop';

  final PlatformKind _platform;
  final String _executablePath;
  final String _homeDirectory;
  final String? _configHome;
  final AutoStartProcessRunner _runProcess;

  bool get isSupported =>
      _platform == PlatformKind.macos ||
      _platform == PlatformKind.windows ||
      _platform == PlatformKind.linux;

  /// Applies the requested state. Returns false only when the platform has no
  /// startup mechanism or the OS rejected the change.
  Future<bool> apply(bool enabled) async {
    if (!isSupported) return false;
    try {
      final ok = switch (_platform) {
        PlatformKind.macos =>
          enabled ? await _enableMacos() : await _disableMacos(),
        PlatformKind.windows =>
          enabled ? await _enableWindows() : await _disableWindows(),
        PlatformKind.linux =>
          enabled ? await _enableLinux() : await _disableLinux(),
        _ => false,
      };
      if (!ok) {
        AppLogger.instance.warn(
          'startup',
          'Auto-start ${enabled ? 'enable' : 'disable'} failed',
        );
      }
      return ok;
    } catch (error, stack) {
      AppLogger.instance.warn(
        'startup',
        'Auto-start ${enabled ? 'enable' : 'disable'} failed',
        error: error,
        stackTrace: stack,
      );
      return false;
    }
  }

  /// Reads back the entry that [apply] manages. Used by tests and diagnostics;
  /// the app itself keeps the user's setting as the source of truth.
  Future<bool> isRegistered() async {
    if (!isSupported) return false;
    switch (_platform) {
      case PlatformKind.macos:
        return File(_macosPlistPath).exists();
      case PlatformKind.linux:
        return File(_linuxDesktopPath).exists();
      case PlatformKind.windows:
        final result = await _runProcess('reg', [
          'query',
          _windowsRunKey,
          '/v',
          _windowsValueName,
        ]);
        return result.exitCode == 0;
      default:
        return false;
    }
  }

  Future<bool> _enableMacos() async {
    if (_executablePath.contains('/AppTranslocation/')) {
      // The app is running from a mounted DMG/translocated copy; that path
      // disappears on reboot, so registering it would create a broken login
      // item. The user needs to move OpenNote to /Applications first.
      AppLogger.instance.warn(
        'startup',
        'Skipping auto-start for a translocated app copy',
      );
      return false;
    }
    final file = File(_macosPlistPath);
    final content = _macosPlist();
    // Rewriting an unchanged login item makes macOS announce "Background Items
    // Added" again on every launch, so only touch the file when it changed.
    if (await file.exists() && await file.readAsString() == content) {
      return true;
    }
    await file.parent.create(recursive: true);
    await file.writeAsString(content, flush: true);
    return true;
  }

  Future<bool> _disableMacos() async {
    final file = File(_macosPlistPath);
    if (await file.exists()) await file.delete();
    return true;
  }

  String get _macosPlistPath => p.join(
    _homeDirectory,
    'Library',
    'LaunchAgents',
    '$_launchAgentLabel.plist',
  );

  String _macosPlist() {
    final executable = _xmlEscape(_executablePath);
    final label = _xmlEscape(_launchAgentLabel);
    return '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$label</string>
  <key>ProgramArguments</key>
  <array>
    <string>$executable</string>
    <string>$_hiddenFlag</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>ProcessType</key>
  <string>Interactive</string>
</dict>
</plist>
''';
  }

  Future<bool> _enableWindows() async {
    final command = '"$_executablePath" $_hiddenFlag';
    final current = await _runProcess('reg', [
      'query',
      _windowsRunKey,
      '/v',
      _windowsValueName,
    ]);
    if (current.exitCode == 0 && current.stdout.toString().contains(command)) {
      return true;
    }
    final result = await _runProcess('reg', [
      'add',
      _windowsRunKey,
      '/v',
      _windowsValueName,
      '/t',
      'REG_SZ',
      '/d',
      command,
      '/f',
    ]);
    return result.exitCode == 0;
  }

  Future<bool> _disableWindows() async {
    final result = await _runProcess('reg', [
      'delete',
      _windowsRunKey,
      '/v',
      _windowsValueName,
      '/f',
    ]);
    // A missing value means the desired state is already in place. Only report
    // a failure when the key exists but could not be removed.
    if (result.exitCode == 0) return true;
    final exists = await _runProcess('reg', [
      'query',
      _windowsRunKey,
      '/v',
      _windowsValueName,
    ]);
    return exists.exitCode != 0;
  }

  Future<bool> _enableLinux() async {
    final file = File(_linuxDesktopPath);
    final content = _linuxDesktopEntry();
    if (await file.exists() && await file.readAsString() == content) {
      return true;
    }
    await file.parent.create(recursive: true);
    await file.writeAsString(content, flush: true);
    return true;
  }

  Future<bool> _disableLinux() async {
    final file = File(_linuxDesktopPath);
    if (await file.exists()) await file.delete();
    return true;
  }

  String get _linuxDesktopPath {
    final config =
        _configHome ??
        (Platform.environment['XDG_CONFIG_HOME']?.isNotEmpty == true
            ? Platform.environment['XDG_CONFIG_HOME']!
            : p.join(_homeDirectory, '.config'));
    return p.join(config, 'autostart', _linuxFileName);
  }

  String _linuxDesktopEntry() {
    final executable = _desktopExecQuote(_executablePath);
    return '''[Desktop Entry]
Type=Application
Name=OpenNote
Comment=OpenNote 智能笔记与提醒
Exec=$executable $_hiddenFlag
Terminal=false
X-GNOME-Autostart-enabled=true
''';
  }

  /// Quotes an Exec value for a `.desktop` entry, then escapes the small set
  /// of desktop-entry escape sequences inside it.
  static String _desktopExecQuote(String value) {
    final escaped = value
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll(r'$', r'\$')
        .replaceAll('`', r'\`');
    return '"$escaped"';
  }

  static String _xmlEscape(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}
