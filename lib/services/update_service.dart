// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import '../core/app_info.dart';
import '../core/logger.dart';
import '../core/network_logging.dart';
import '../domain/app_release.dart';

typedef UpdateProgress =
    void Function(double progress, double speedMbps, int received, int total);

class UpdateException implements Exception {
  const UpdateException(this.message, {this.detail});
  final String message;
  final String? detail;

  @override
  String toString() => detail == null ? message : '$message（$detail）';
}

/// Talks to GitHub Releases and downloads the installer for this platform.
///
/// The service has no UI state; [UpdateController] owns the state machine and
/// Settings → About renders it.
class UpdateService {
  /// Set with `--dart-define=OPENNOTE_UPDATE_FEED=...` to exercise the update
  /// UI against a staging/local release feed. Empty in normal builds.
  static const _feedOverride = String.fromEnvironment('OPENNOTE_UPDATE_FEED');

  UpdateService({
    Dio? dio,
    Uri? releasesUri,
    String? assetExtension,
    List<String>? assetKeywords,
    Future<Directory> Function()? downloadsDirectory,
    Future<void> Function(String path)? installerOpener,
  }) : _dio =
           dio ??
           (Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 15),
               receiveTimeout: const Duration(seconds: 30),
               headers: const {
                 'Accept': 'application/vnd.github+json',
                 'X-GitHub-Api-Version': '2022-11-28',
               },
             ),
           )..interceptors.add(appNetworkLogger('update'))),
       _releasesUri =
           releasesUri ??
           (_feedOverride.isNotEmpty
               ? Uri.parse(_feedOverride)
               : Uri.parse(
                   'https://api.github.com/repos/The-Flash-7/open-note/releases'
                   '?per_page=30',
                 )),
       _assetExtension = assetExtension ?? AppInfo.updateAssetExtension,
       _assetKeywords = assetKeywords ?? AppInfo.updateAssetKeywords,
       _downloadsDirectory = downloadsDirectory ?? _defaultDownloadsDirectory,
       _installerOpener = installerOpener;

  final Dio _dio;
  final Uri _releasesUri;
  final String _assetExtension;
  final List<String> _assetKeywords;
  final Future<Directory> Function() _downloadsDirectory;
  final Future<void> Function(String path)? _installerOpener;

  /// Newest non-prerelease installer newer than [AppInfo.version].
  Future<AppRelease?> checkForUpdate() async {
    final Response<Object?> response;
    try {
      response = await _dio.getUri<Object?>(
        _releasesUri,
        options: Options(responseType: ResponseType.json),
      );
    } on DioException catch (error, stack) {
      AppLogger.instance.warn(
        'update',
        'Update check failed',
        error: error,
        stackTrace: stack,
      );
      throw UpdateException('暂时无法检查更新', detail: _networkDetail(error));
    }
    if (response.statusCode != 200) {
      if (response.statusCode == 403 || response.statusCode == 429) {
        throw const UpdateException(
          '暂时无法检查更新',
          detail: 'GitHub 请求过于频繁或当前网络受限，请稍后再试',
        );
      }
      throw UpdateException(
        '暂时无法检查更新',
        detail: 'GitHub 返回了 HTTP ${response.statusCode}',
      );
    }
    final data = response.data;
    if (data is! List) {
      throw const UpdateException('更新服务返回了无法识别的数据');
    }
    for (final item in data.whereType<Map>()) {
      final json = item.cast<String, Object?>();
      if (json['draft'] == true || json['prerelease'] == true) continue;
      final release = AppRelease.fromGitHub(
        json,
        assetExtension: _assetExtension,
        assetKeywords: _assetKeywords,
      );
      if (release.version.isEmpty) continue;
      if (isNewerVersion(release.version, AppInfo.version)) return release;
    }
    return null;
  }

  /// Download to the user's Downloads folder, validate the bytes, then return
  /// the final path. A `.part` suffix keeps a cancelled transfer from looking
  /// like an installer.
  Future<String> download(
    AppRelease release, {
    UpdateProgress? onProgress,
    CancelToken? cancelToken,
  }) async {
    if (!release.hasInstaller) {
      throw const UpdateException('这个版本没有提供当前平台的安装包');
    }
    final directory = await _downloadsDirectory();
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    final fileName = _safeFileName(
      release.assetName.isEmpty
          ? 'OpenNote-v${release.version}.$_assetExtension'
          : release.assetName,
    );
    final target = File('${directory.path}/$fileName');
    if (await target.exists()) {
      final size = await target.length();
      if (release.assetSize <= 0 || size == release.assetSize) {
        await _validate(target);
        return target.path;
      }
      await target.delete();
    }

    final partial = File('${target.path}.part');
    if (await partial.exists()) await partial.delete();

    final stopwatch = Stopwatch()..start();
    UpdateException? lastError;
    for (var attempt = 0; attempt < 3; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(Duration(seconds: attempt * 2));
      }
      try {
        await _dio.download(
          release.downloadUrl,
          partial.path,
          cancelToken: cancelToken,
          deleteOnError: true,
          onReceiveProgress: (received, total) {
            final elapsed = stopwatch.elapsedMilliseconds / 1000;
            final speed = elapsed > 0 ? received / elapsed / 1024 / 1024 : 0.0;
            onProgress?.call(
              total > 0 ? received / total : 0.0,
              speed,
              received,
              total,
            );
          },
        );
        await _validate(partial, expectedSize: release.assetSize);
        if (await target.exists()) await target.delete();
        await partial.rename(target.path);
        return target.path;
      } on DioException catch (error, stack) {
        if (CancelToken.isCancel(error)) {
          if (await partial.exists()) await partial.delete();
          rethrow;
        }
        AppLogger.instance.warn(
          'update',
          'Installer download failed',
          error: error,
          stackTrace: stack,
        );
        lastError = UpdateException('下载安装包失败', detail: _networkDetail(error));
        if (await partial.exists()) await partial.delete();
      } on UpdateException catch (error, stack) {
        AppLogger.instance.warn(
          'update',
          'Installer validation failed',
          error: error,
          stackTrace: stack,
        );
        lastError = error;
        if (await partial.exists()) await partial.delete();
      }
    }
    throw lastError ?? const UpdateException('下载安装包失败');
  }

  Future<void> _validate(File file, {int expectedSize = 0}) async {
    if (!await file.exists()) {
      throw const UpdateException('下载文件不存在');
    }
    final size = await file.length();
    final head = await file
        .openRead(0, size < 512 ? size : 512)
        .fold<List<int>>(<int>[], (buffer, chunk) => buffer..addAll(chunk));
    final preview = String.fromCharCodes(head).trimLeft().toLowerCase();
    if (preview.startsWith('<!doctype') ||
        preview.startsWith('<html') ||
        preview.startsWith('{')) {
      throw const UpdateException('下载到的不是安装包', detail: '可能是错误页面');
    }
    if (size < 1024 * 1024) {
      throw UpdateException(
        '安装包不完整',
        detail: '${(size / 1024).toStringAsFixed(1)} KB',
      );
    }
    if (expectedSize > 0 && size != expectedSize) {
      throw UpdateException(
        '安装包下载不完整',
        detail:
            '${(size / 1024 / 1024).toStringAsFixed(1)} / '
            '${(expectedSize / 1024 / 1024).toStringAsFixed(1)} MB',
      );
    }
  }

  Future<void> openInstaller(String path) async {
    final opener = _installerOpener;
    if (opener != null) {
      await opener(path);
      return;
    }
    if (!await File(path).exists()) {
      throw const UpdateException('安装包不存在，请重新下载');
    }
    if (Platform.isMacOS) {
      final result = await Process.run('open', [path]);
      if (result.exitCode != 0) {
        throw UpdateException('无法打开安装包', detail: '${result.stderr}');
      }
    } else if (Platform.isWindows) {
      await Process.start(path, const [], mode: ProcessStartMode.detached);
    } else if (Platform.isLinux) {
      final result = await Process.run('xdg-open', [path]);
      if (result.exitCode != 0) {
        throw UpdateException('无法打开安装包', detail: '${result.stderr}');
      }
    } else {
      throw const UpdateException('当前平台暂不支持自动打开安装包');
    }
  }

  /// Numeric component comparison. A missing component is zero, so `3.1`
  /// equals `3.1.0` and `3.10.0` is newer than `3.9.9`.
  static bool isNewerVersion(String remote, String local) {
    final remoteParts = _versionParts(remote);
    final localParts = _versionParts(local);
    // A tag such as `latest` or `nightly` is not a version we can order.
    if (remoteParts == null) return false;
    if (localParts == null) {
      return AppRelease.normalizeVersion(remote) !=
          AppRelease.normalizeVersion(local);
    }
    final length = remoteParts.length > localParts.length
        ? remoteParts.length
        : localParts.length;
    for (var index = 0; index < length; index++) {
      final left = index < remoteParts.length ? remoteParts[index] : 0;
      final right = index < localParts.length ? localParts[index] : 0;
      if (left > right) return true;
      if (left < right) return false;
    }
    return false;
  }

  static List<int>? _versionParts(String raw) {
    final core = AppRelease.normalizeVersion(raw);
    if (core.isEmpty) return null;
    final parts = core.split('.');
    final numbers = <int>[];
    for (final part in parts) {
      final digits = RegExp(r'^\d+').firstMatch(part)?.group(0);
      if (digits == null) return null;
      numbers.add(int.parse(digits));
    }
    return numbers;
  }

  static String _networkDetail(DioException error) {
    final status = error.response?.statusCode;
    if (status != null) return 'HTTP $status';
    return switch (error.type) {
      DioExceptionType.connectionTimeout => '连接 GitHub 超时',
      DioExceptionType.sendTimeout => '发送请求超时',
      DioExceptionType.receiveTimeout => 'GitHub 响应超时',
      DioExceptionType.transformTimeout => '解析 GitHub 响应超时',
      DioExceptionType.connectionError => '当前网络无法访问 GitHub，可以稍后再试或检查代理设置',
      DioExceptionType.badCertificate => 'HTTPS 证书校验失败',
      DioExceptionType.cancel => '请求已取消',
      DioExceptionType.badResponse => 'GitHub 返回了异常响应',
      DioExceptionType.unknown => '当前网络无法访问 GitHub，可以稍后再试或检查代理设置',
    };
  }

  static Future<Directory> _defaultDownloadsDirectory() async {
    try {
      final directory = await getDownloadsDirectory();
      if (directory != null) return directory;
    } catch (_) {}
    final home =
        Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
    if (home != null && home.isNotEmpty) {
      return Directory('$home/Downloads');
    }
    return Directory.systemTemp;
  }

  String _safeFileName(String raw) {
    final value = raw.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    return value.isEmpty ? 'OpenNote-update.$_assetExtension' : value;
  }
}
