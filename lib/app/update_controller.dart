// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_info.dart';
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
  CancelToken? _cancelToken;

  UpdateState get state => _state;
  AppRelease? get release => _release;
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

  bool get isBusy =>
      _state == UpdateState.checking || _state == UpdateState.downloading;

  /// Called once from [AppServices.warmUp]. A second launch (or a manual check)
  /// still works even when this was disabled.
  Future<void> checkIfEnabled({bool silent = true}) async {
    if (_checkedThisSession) return;
    _checkedThisSession = true;
    if (!autoCheck) return;
    await checkForUpdate(silent: silent);
  }

  Future<void> checkForUpdate({bool silent = false}) async {
    if (isBusy) return;
    _checkedThisSession = true;
    _state = UpdateState.checking;
    _error = null;
    _release = null;
    _notify();
    try {
      final release = await service.checkForUpdate();
      _release = release;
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
      return '网络请求失败：${error.message ?? error.type.name}';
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
