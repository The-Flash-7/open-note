// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_info.dart';
import '../core/logger.dart';
import '../domain/app_announcement.dart';
import '../domain/app_release.dart';
import '../services/settings_store.dart';
import '../services/update_service.dart';

enum UpdateState {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  downloaded,
  error,
}

/// App-wide update state. The network service stays dumb; this controller owns
/// retries, cancellation, progress and the one automatic check per launch.
class UpdateController extends ChangeNotifier {
  UpdateController({required this.service, required this.settings});

  final UpdateService service;
  final SettingsStore settings;

  UpdateState _state = UpdateState.idle;
  AppRelease? _release;
  double _progress = 0;
  double _speedMbps = 0;
  int _received = 0;
  int _total = 0;
  String? _error;
  String? _downloadedPath;
  bool _installerOpened = false;
  bool _checkedThisSession = false;
  bool _promptDismissed = false;
  List<AppAnnouncement> _announcements = const [];
  final Set<String> _acknowledgedThisSession = {};
  final Set<String> _mutedThisSession = {};
  CancelToken? _cancelToken;

  UpdateState get state => _state;
  AppRelease? get release => _release;
  List<AppAnnouncement> get announcements => List.unmodifiable(_announcements);

  /// The first active announcement the user has not acknowledged or muted.
  /// The shell gives announcements the corner slot before an update prompt.
  AppAnnouncement? get currentAnnouncement {
    final now = DateTime.now();
    final acknowledged = {
      ...settings.settings.acknowledgedAnnouncements,
      ..._acknowledgedThisSession,
    };
    final muted = {
      ...settings.settings.mutedAnnouncements,
      ..._mutedThisSession,
    };
    for (final announcement in _announcements) {
      if (!announcement.isActiveAt(now)) continue;
      if (muted.contains(announcement.identity)) continue;
      if (acknowledged.contains(announcement.acknowledgementKey)) continue;
      return announcement;
    }
    return null;
  }

  double get progress => _progress;
  double get speedMbps => _speedMbps;
  int get receivedBytes => _received;
  int get totalBytes => _total;
  String? get error => _error;
  String? get downloadedPath => _downloadedPath;
  bool get installerOpened => _installerOpened;
  bool get autoCheck => settings.settings.autoCheckUpdate;
  bool get hasUpdate => _release != null && _state == UpdateState.available;

  /// True while a newer release is known, including while downloading and
  /// after the user dismisses the floating card. Navigation dots use this so
  /// the update can still be found in Settings → About.
  bool get hasPendingUpdate {
    if (_release == null) return false;
    return switch (_state) {
      UpdateState.available ||
      UpdateState.downloading ||
      UpdateState.downloaded ||
      UpdateState.error => true,
      _ => false,
    };
  }

  /// The corner card is shown once per found release, until the user chooses
  /// "稍后" or closes it. Dots and the About page remain available.
  bool get showUpdatePrompt => hasPendingUpdate && !_promptDismissed;

  bool get showAnnouncementPrompt => currentAnnouncement != null;

  bool get isBusy =>
      _state == UpdateState.checking || _state == UpdateState.downloading;

  /// Called once from [AppServices.warmUp]. Announcements are independent of
  /// the automatic-update switch: they are always read at launch. Version
  /// checks only run when [autoCheck] is enabled.
  Future<void> checkOnLaunch({bool silent = true}) async {
    if (_checkedThisSession) return;
    _checkedThisSession = true;
    if (autoCheck) {
      await checkForUpdate(silent: silent);
    } else {
      await _checkAnnouncements();
    }
  }

  /// Best-effort announcement refresh when version checks are off. Failures
  /// stay out of the update state so the About page does not report an update
  /// error the user did not ask for.
  Future<void> _checkAnnouncements() async {
    try {
      final announcements = await service.checkAnnouncements();
      _announcements = announcements;
      _notify();
    } catch (error, stack) {
      AppLogger.instance.warn(
        'update',
        'Announcement check failed',
        error: error,
        stackTrace: stack,
      );
    }
  }

  Future<void> checkForUpdate({bool silent = false}) async {
    if (isBusy) return;
    _checkedThisSession = true;
    _state = UpdateState.checking;
    _error = null;
    _release = null;
    _notify();
    try {
      final result = await service.check();
      final release = result.release;
      _release = release;
      _announcements = result.announcements;
      _state = release == null ? UpdateState.upToDate : UpdateState.available;
      if (release != null) _promptDismissed = false;
    } catch (error) {
      _state = UpdateState.error;
      _error = _friendly(error);
      if (!silent) _release = null;
    }
    _notify();
  }

  Future<void> downloadAndInstall() async {
    final release = _release;
    if (release == null || _state == UpdateState.downloading) return;
    if (!release.hasInstaller) {
      await openReleasePage();
      return;
    }
    _state = UpdateState.downloading;
    _progress = 0;
    _speedMbps = 0;
    _received = 0;
    _total = release.assetSize;
    _error = null;
    _downloadedPath = null;
    _installerOpened = false;
    _cancelToken = CancelToken();
    _notify();
    try {
      final path = await service.download(
        release,
        cancelToken: _cancelToken,
        onProgress: (progress, speed, received, total) {
          final next = progress.clamp(0.0, 1.0).toDouble();
          final shouldNotify =
              total <= 0 ||
              (next - _progress).abs() >= 0.01 ||
              received == total;
          _progress = next;
          _speedMbps = speed;
          _received = received;
          _total = total > 0 ? total : release.assetSize;
          if (shouldNotify) _notify();
        },
      );
      _downloadedPath = path;
      _state = UpdateState.downloaded;
      _notify();
      try {
        await service.openInstaller(path);
        _installerOpened = true;
      } catch (error) {
        _error = '安装包已下载，但自动打开失败：${_friendly(error)}';
      }
      _notify();
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) {
        _state = UpdateState.available;
        _error = '下载已取消';
      } else {
        _state = UpdateState.error;
        _error = _friendly(error);
      }
      _notify();
    } catch (error) {
      _state = UpdateState.error;
      _error = _friendly(error);
      _notify();
    } finally {
      _cancelToken = null;
    }
  }

  void cancelDownload() {
    _cancelToken?.cancel('cancelled by user');
  }

  /// Hides the floating card but keeps the pending release, the dots and the
  /// About card intact. This is deliberately different from cancelling: the
  /// user asked to be reminded later, not to forget the update.
  void dismissUpdatePrompt() {
    if (!showUpdatePrompt) return;
    _promptDismissed = true;
    _notify();
  }

  /// 「知道了」: acknowledge this exact id+version. A later feed revision with
  /// a new version can surface the same announcement again, while this version
  /// will not nag on future launches.
  Future<void> acknowledgeAnnouncement() async {
    final announcement = currentAnnouncement;
    if (announcement == null) return;
    final key = announcement.acknowledgementKey;
    _acknowledgedThisSession.add(key);
    _notify();
    await settings.patch((s) {
      final keys = [...s.acknowledgedAnnouncements];
      if (!keys.contains(key)) keys.add(key);
      return s.copyWith(acknowledgedAnnouncements: keys);
    });
  }

  /// 「不再提醒」: suppress the stable identity of this announcement across
  /// future versions and feed revisions.
  Future<void> muteAnnouncement() async {
    final announcement = currentAnnouncement;
    if (announcement == null) return;
    final identity = announcement.identity;
    _mutedThisSession.add(identity);
    _notify();
    await settings.patch((s) {
      final ids = [...s.mutedAnnouncements];
      if (!ids.contains(identity)) ids.add(identity);
      return s.copyWith(mutedAnnouncements: ids);
    });
  }

  Future<void> openDownloaded() async {
    final path = _downloadedPath;
    if (path == null) return;
    try {
      await service.openInstaller(path);
      _installerOpened = true;
      _error = null;
    } catch (error) {
      _error = '无法打开安装包：${_friendly(error)}';
    }
    _notify();
  }

  Future<void> openReleasePage() async {
    final uri = Uri.tryParse(_release?.htmlUrl ?? '');
    if (uri == null ||
        !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      _error = '无法打开浏览器，请访问 GitHub Releases 页面';
      _notify();
    }
  }

  Future<void> setAutoCheck(bool value) async {
    await settings.patch((s) => s.copyWith(autoCheckUpdate: value));
    _notify();
    if (value && _state == UpdateState.idle) {
      await checkForUpdate(silent: true);
    }
  }

  String get currentVersion => 'v${AppInfo.version} · build ${AppInfo.build}';

  String _friendly(Object error) {
    if (error is UpdateException) return error.toString();
    if (error is DioException) {
      return '网络连接中断，请检查网络后重试';
    }
    return error.toString();
  }

  void _notify() {
    if (!hasListeners) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _cancelToken?.cancel('controller disposed');
    super.dispose();
  }
}
