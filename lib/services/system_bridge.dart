// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../core/logger.dart';
import '../core/platform_info.dart';
import 'pdf_html_exporter.dart';

class SystemScheduleResult {
  const SystemScheduleResult({
    required this.ok,
    this.externalId,
    this.provider = 'system',
    this.message,
    this.fallbackPath,
  });

  final bool ok;
  final String? externalId;
  final String provider;
  final String? message;
  final String? fallbackPath;
}

/// What macOS currently allows, without prompting the user.
class SystemPermissions {
  const SystemPermissions({
    this.calendar = 'unknown',
    this.reminders = 'unknown',
    this.notifications = 'unknown',
  });

  final String calendar;
  final String reminders;
  final String notifications;

  static const _granted = 'granted';

  bool get calendarGranted => calendar == _granted;
  bool get remindersGranted => reminders == _granted;
  bool get notificationsGranted => notifications == _granted;

  /// True when the user has already answered the prompt (either way), so a
  /// second request would be a no-op and the system settings link is the only
  /// way forward.
  bool get calendarDecided => calendar != 'notDetermined';
  bool get remindersDecided => reminders != 'notDetermined';

  bool get anyCalendarAccess => calendarGranted || remindersGranted;
}

/// Bridge to native calendars/reminders/notifications. Unsupported desktop
/// platforms degrade to an .ics file plus an in-app reminder.
class SystemBridge {
  SystemBridge({Directory? exportDirectory, this.exportDirectoryOf})
    : _fallbackExportDirectory = exportDirectory;

  static const MethodChannel _channel = MethodChannel(
    'net.zsdn.opennote/system',
  );

  final Directory? _fallbackExportDirectory;

  /// Resolved lazily so a folder picked in settings applies without restarting
  /// the app or rebuilding every tool that holds this bridge.
  final Directory? Function()? exportDirectoryOf;

  Directory? get exportDirectory =>
      exportDirectoryOf?.call() ?? _fallbackExportDirectory;

  /// Reads the current authorization state. Returns null when the platform has
  /// no native calendar integration (Windows/Linux), where the settings page
  /// falls back to the .ics explanation.
  Future<SystemPermissions?> permissions() async {
    if (!PlatformInfo.detect().supportsSystemCalendar) return null;
    try {
      final result = await _channel.invokeMethod<Map<Object?, Object?>>(
        'permissionStatus',
      );
      if (result == null) return null;
      return SystemPermissions(
        calendar: result['calendar']?.toString() ?? 'unknown',
        reminders: result['reminders']?.toString() ?? 'unknown',
        notifications: result['notifications']?.toString() ?? 'unknown',
      );
    } on PlatformException catch (error) {
      AppLogger.instance.warn(
        'system',
        'Permission status failed',
        error: error,
      );
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<bool> requestCalendarPermissions() async {
    if (!PlatformInfo.detect().supportsSystemCalendar) return false;
    try {
      final result = await _channel.invokeMethod<bool>('requestPermissions');
      return result ?? false;
    } on PlatformException catch (error) {
      AppLogger.instance.warn(
        'system',
        'Permission request failed',
        error: error,
      );
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<SystemScheduleResult> scheduleReminder({
    required String title,
    String? notes,
    DateTime? at,
    String? taskId,
    bool preferSystemApp = true,
  }) async {
    if (at == null) {
      return const SystemScheduleResult(
        ok: false,
        provider: 'none',
        message: '没有时间，仅保存在应用内',
      );
    }
    if (preferSystemApp && PlatformInfo.detect().supportsSystemCalendar) {
      try {
        final result = await _channel.invokeMethod<Map<Object?, Object?>>(
          'scheduleReminder',
          {
            'id': taskId,
            'title': title,
            'notes': notes,
            'at': at.millisecondsSinceEpoch,
          },
        );
        if (result != null) {
          return SystemScheduleResult(
            ok: result['ok'] == true,
            externalId: result['id']?.toString(),
            provider: result['provider']?.toString() ?? 'system',
            message: result['message']?.toString(),
          );
        }
      } on PlatformException catch (error) {
        AppLogger.instance.warn('system', 'Reminder failed', error: error);
      } on MissingPluginException {
        // Fall through to ICS.
      }
    }
    final path = await _exportIcs(title: title, notes: notes, start: at);
    return SystemScheduleResult(
      ok: path != null,
      provider: 'ics',
      fallbackPath: path,
      message: path == null ? '当前平台不支持系统提醒' : '已导出日历文件',
    );
  }

  Future<SystemScheduleResult> scheduleEvent({
    required String title,
    String? notes,
    required DateTime start,
    DateTime? end,
    String? location,
    bool preferSystemApp = true,
  }) async {
    final effectiveEnd = end ?? start.add(const Duration(hours: 1));
    if (preferSystemApp && PlatformInfo.detect().supportsSystemCalendar) {
      try {
        final result = await _channel
            .invokeMethod<Map<Object?, Object?>>('scheduleEvent', {
              'title': title,
              'notes': notes,
              'start': start.millisecondsSinceEpoch,
              'end': effectiveEnd.millisecondsSinceEpoch,
              'location': location,
            });
        if (result != null) {
          return SystemScheduleResult(
            ok: result['ok'] == true,
            externalId: result['id']?.toString(),
            provider: result['provider']?.toString() ?? 'system',
            message: result['message']?.toString(),
          );
        }
      } on PlatformException catch (error) {
        AppLogger.instance.warn(
          'system',
          'Calendar event failed',
          error: error,
        );
      } on MissingPluginException {
        // Fall through.
      }
    }
    final path = await _exportIcs(
      title: title,
      notes: notes,
      start: start,
      end: effectiveEnd,
      location: location,
    );
    return SystemScheduleResult(
      ok: path != null,
      provider: 'ics',
      fallbackPath: path,
      message: path == null ? '无法写入日历文件' : '已导出日历文件',
    );
  }

  /// Renders HTML to a paginated A4 PDF in the exports folder.
  ///
  /// macOS uses the WebKit bridge so the output matches the in-app preview.
  /// Windows, Linux, iOS and Android use the bundled Dart renderer, so the
  /// feature never depends on an external browser, Python or LaTeX install.
  Future<String?> exportPdf({
    required String html,
    required String suggestedName,
  }) async {
    final directory = exportDirectory;
    if (directory == null) return null;
    try {
      await directory.create(recursive: true);
      final cleaned = suggestedName
          .trim()
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final base = cleaned.isEmpty ? 'OpenNote' : cleaned;
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final file = File('${directory.path}/$base-$stamp.pdf');

      if (Platform.isMacOS) {
        try {
          final ok = await _channel.invokeMethod<bool>('exportPdf', {
            'html': html,
            'path': file.path,
          });
          if (ok == true && file.existsSync()) {
            final handle = await file.open();
            final header = await handle.read(5);
            await handle.close();
            if (String.fromCharCodes(header) == '%PDF-') return file.path;
          }
        } on MissingPluginException {
          // Fall through to the self-contained renderer.
        } on PlatformException catch (error) {
          AppLogger.instance.warn(
            'system',
            'Native PDF export failed; using Dart renderer',
            error: error,
          );
        }
      }

      final bytes = await PdfHtmlExporter.render(html);
      await file.writeAsBytes(bytes, flush: true);
      return file.existsSync() ? file.path : null;
    } catch (error) {
      AppLogger.instance.warn('system', 'PDF export failed', error: error);
      return null;
    }
  }

  /// Opens a file or folder with the system default application.
  ///
  /// Export results come back as absolute paths; without this the only way to
  /// reach one was to copy the path into Finder by hand.
  Future<bool> openPath(String path) async {
    final target = path.trim();
    if (target.isEmpty) return false;
    try {
      final result = Platform.isWindows
          ? await Process.run('explorer', [target])
          : Platform.isMacOS
          ? await Process.run('open', [target])
          : await Process.run('xdg-open', [target]);
      if (result.exitCode == 0) return true;
    } catch (error) {
      AppLogger.instance.warn('system', 'Opening $target failed', error: error);
    }
    return false;
  }

  /// Shows a file in the system file manager, selected when possible.
  Future<bool> revealPath(String path) async {
    final target = path.trim();
    if (target.isEmpty) return false;
    try {
      final result = Platform.isWindows
          ? await Process.run('explorer', ['/select,${target}'])
          : Platform.isMacOS
          ? await Process.run('open', ['-R', target])
          : await Process.run('xdg-open', [File(target).parent.path]);
      if (result.exitCode == 0) return true;
    } catch (error) {
      AppLogger.instance.warn(
        'system',
        'Revealing $target failed',
        error: error,
      );
    }
    return false;
  }

  Future<void> notify({required String title, required String body}) async {
    try {
      await _channel.invokeMethod<void>('notify', {
        'title': title,
        'body': body,
      });
      return;
    } on MissingPluginException {
      // no-op
    } on PlatformException {
      // no-op
    }
    final platform = PlatformInfo.detect();
    if (platform.kind == PlatformKind.linux) {
      try {
        // Critical + never-expire keeps the notification visible until the
        // user dismisses it, matching the desktop behavior.
        await Process.run('notify-send', [
          '-u',
          'critical',
          '-t',
          '0',
          '-a',
          'OpenNote',
          '--',
          title,
          body,
        ]);
      } catch (_) {}
    } else if (platform.kind == PlatformKind.windows) {
      await _windowsToast(title, body);
    }
  }

  Future<void> _windowsToast(String title, String body) async {
    try {
      // A normal Windows toast is dismissed by the shell after a few seconds.
      // The reminder scenario is the OS-provided persistent type, and it is
      // only honored when the toast has a button that activates in the
      // background. The button is also the user's explicit "close" action.
      const template = r'''
[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
[Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom, ContentType = WindowsRuntime] | Out-Null

$errorActionPreference = 'Stop'
$xml = '<toast scenario="reminder" duration="long"><visual><binding template="ToastGeneric"><text>__TITLE__</text><text>__BODY__</text></binding></visual><actions><action content="关闭" arguments="dismiss" activationType="background"/></actions></toast>'
$document = New-Object Windows.Data.Xml.Dom.XmlDocument
$document.LoadXml($xml)
$toast = [Windows.UI.Notifications.ToastNotification]::new($document)
try {
  [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('net.zsdn.opennote').Show($toast)
} catch {
  # Developer builds do not have the Start Menu shortcut that registers our
  # AppUserModelID. Borrow the built-in PowerShell identity so the notification
  # still reaches the user instead of disappearing completely.
  $fallback = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
  [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($fallback).Show($toast)
}
''';
      final script = template
          .replaceAll('__TITLE__', _powershellXmlText(title))
          .replaceAll('__BODY__', _powershellXmlText(body));
      final stamp = DateTime.now().microsecondsSinceEpoch;
      final file = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}opennote_toast_$stamp.ps1',
      );
      // Windows PowerShell 5.1 reads BOM-less scripts in the ANSI codepage,
      // which would mangle the Chinese close label.
      await file.writeAsBytes([
        0xEF,
        0xBB,
        0xBF,
        ...utf8.encode(script),
      ], flush: true);
      await Process.run('powershell', [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        file.path,
      ]);
      try {
        await file.delete();
      } catch (_) {}
    } catch (_) {
      // Notifications are best-effort; the task remains in the app.
    }
  }

  static String _powershellXmlText(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  Future<String?> _exportIcs({
    required String title,
    String? notes,
    required DateTime start,
    DateTime? end,
    String? location,
  }) async {
    final directory = exportDirectory;
    if (directory == null) return null;
    try {
      await directory.create(recursive: true);
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final file = File('${directory.path}/opennote_$stamp.ics');
      String escape(String value) => value
          .replaceAll('\\', '\\\\')
          .replaceAll('\n', '\\n')
          .replaceAll(',', '\\,')
          .replaceAll(';', '\\;');
      String format(DateTime value) => value
          .toUtc()
          .toIso8601String()
          .replaceAll(RegExp(r'[-:]'), '')
          .split('.')
          .first;
      final effectiveEnd = end ?? start.add(const Duration(hours: 1));
      final content = [
        'BEGIN:VCALENDAR',
        'VERSION:2.0',
        'PRODID:-//OpenNote//Agent Harness//CN',
        'BEGIN:VEVENT',
        'UID:opennote-$stamp@zsdn.net',
        'DTSTAMP:${format(DateTime.now())}',
        'DTSTART:${format(start)}',
        'DTEND:${format(effectiveEnd)}',
        'SUMMARY:${escape(title)}',
        if (notes != null && notes.isNotEmpty) 'DESCRIPTION:${escape(notes)}',
        if (location != null && location.isNotEmpty)
          'LOCATION:${escape(location)}',
        'BEGIN:VALARM',
        'TRIGGER:-PT15M',
        'ACTION:DISPLAY',
        'DESCRIPTION:${escape(title)}',
        'END:VALARM',
        'END:VEVENT',
        'END:VCALENDAR',
      ].join('\r\n');
      await file.writeAsString(content);
      return file.path;
    } catch (error) {
      AppLogger.instance.warn('system', 'Failed to write ICS', error: error);
      return null;
    }
  }
}
