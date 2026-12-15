// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import '../core/app_info.dart';
import '../core/github_mirrors.dart';
import '../core/logger.dart';
import '../core/network_logging.dart';
import '../domain/app_announcement.dart';
import '../domain/app_release.dart';
import '../domain/update_feed.dart';

typedef UpdateProgress =
    void Function(double progress, double speedMbps, int received, int total);

class UpdateException implements Exception {
  const UpdateException(this.message, {this.detail});
  final String message;
  final String? detail;

  @override
  String toString() => detail == null ? message : '$message（$detail）';
}

/// Checks the self-hosted `latest.json` feed, downloads its installer and
/// falls back to GitHub Releases when the feed is unreachable or malformed.
///
/// The service has no UI state; [UpdateController] owns the state machine and
/// Settings → About renders it.
class UpdateService {
  /// Set with `--dart-define=OPENNOTE_UPDATE_FEED=...` to exercise the update
  /// UI against a staging/local `latest.json`. Empty in normal builds.
  static const _feedOverride = String.fromEnvironment('OPENNOTE_UPDATE_FEED');

  UpdateService({
    Dio? dio,
    Uri? releasesUri,
    Uri? feedUri,
    List<String>? releaseMirrors,
    List<String>? downloadMirrors,
    String? assetExtension,
    List<String>? assetKeywords,
    String? feedPlatformKey,
    Future<Directory> Function()? downloadsDirectory,
    Future<void> Function(String path)? installerOpener,
  }) : _dio =
           dio ??
           (Dio(
             BaseOptions(
               // Short enough that a blocked api.github.com falls through to
               // the mirror quickly when the user taps "check for updates".
               connectTimeout: const Duration(seconds: 8),
               receiveTimeout: const Duration(seconds: 30),
               headers: const {
                 'Accept': 'application/vnd.github+json',
                 'X-GitHub-Api-Version': '2022-11-28',
               },
             ),
           )..interceptors.add(appNetworkLogger('update'))),
       _feedUri =
           feedUri ??
           (_feedOverride.isNotEmpty
               ? Uri.parse(_feedOverride)
               : Uri.parse(AppInfo.updateFeedUrl)),
       _releasesUri =
           releasesUri ??
           Uri.parse(
             'https://api.github.com/repos/The-Flash-7/open-note/releases'
             '?per_page=30',
           ),
       _releaseMirrorPrefixes = releaseMirrors,
       _downloadMirrorPrefixes = downloadMirrors,
       _assetExtension = assetExtension ?? AppInfo.updateAssetExtension,
       _assetKeywords = assetKeywords ?? AppInfo.updateAssetKeywords,
       _feedPlatformKey = feedPlatformKey ?? AppInfo.updateFeedKey,
       _downloadsDirectory = downloadsDirectory ?? _defaultDownloadsDirectory,
       _installerOpener = installerOpener;

  final Dio _dio;
  final Uri _feedUri;
  final Uri _releasesUri;
  final List<String>? _releaseMirrorPrefixes;
  final List<String>? _downloadMirrorPrefixes;
  final String _assetExtension;
  final List<String> _assetKeywords;
  final String _feedPlatformKey;
  final Future<Directory> Function() _downloadsDirectory;
  final Future<void> Function(String path)? _installerOpener;

  /// Checks the self-hosted feed first, then falls back to GitHub Releases.
  ///
  /// The feed is authoritative when it answers: it carries announcements and
  /// may deliberately say "no update" while the fallback copy is stale. Only
  /// an unreachable or malformed feed falls through to GitHub.
  Future<UpdateCheckResult> check() async {
    UpdateException? primaryFailure;
    try {
      return await _checkFeed();
    } on UpdateException catch (error, stack) {
      primaryFailure = error;
      AppLogger.instance.warn(
        'update',
        'Self-hosted update feed failed',
        error: error,
        stackTrace: stack,
      );
    } on DioException catch (error, stack) {
      primaryFailure = UpdateException(
        '暂时无法检查更新',
        detail: _networkDetail(error, target: 'OpenNote 更新服务'),
      );
      AppLogger.instance.warn(
        'update',
        'Self-hosted update feed failed',
        error: error,
        stackTrace: stack,
      );
    }
    try {
      return UpdateCheckResult(
        release: await _checkGitHub(),
        usedFallback: true,
      );
    } on UpdateException catch (error) {
      final detail = [
        primaryFailure.toString(),
        if (error.detail != null) error.detail!,
      ].join('；');
      throw UpdateException(
        error.message,
        detail: detail.isEmpty ? null : detail,
      );
    }
  }

  /// Compatibility helper for callers that only need the release.
  Future<AppRelease?> checkForUpdate() async => (await check()).release;

  /// Reads announcements from the self-hosted feed without consulting the
  /// automatic-update setting. Announcements do not have a separate switch and
  /// must not depend on whether version checks are enabled.
  Future<List<AppAnnouncement>> checkAnnouncements() async =>
      (await _checkFeed()).announcements;

  Future<UpdateCheckResult> _checkFeed() async {
    final uri = _feedUri;
    final response = await _dio.getUri<Object?>(
      uri,
      options: Options(
        responseType: ResponseType.json,
        receiveTimeout: const Duration(seconds: 20),
        headers: const {'Accept': 'application/json'},
      ),
    );
    final status = response.statusCode ?? 0;
    if (status != 200) {
      throw UpdateException(
        '更新服务返回了 HTTP $status',
        detail: '${_hostOf(uri.toString())} 暂时不可用',
      );
    }
    final data = response.data;
    if (data is! Map) {
      throw const UpdateException('更新服务返回了无法识别的数据');
    }
    final root = data.map(
      (key, value) => MapEntry(key.toString(), value as Object?),
    );
    final schema = root['schema'];
    if (schema != null && (schema is! num || schema.toInt() != 1)) {
      throw const UpdateException('更新服务版本不受当前客户端支持');
    }
    final rawRelease = root['release'];
    AppRelease? newest;
    if (rawRelease is Map) {
      final release = AppRelease.fromFeed(
        rawRelease.map(
          (key, value) => MapEntry(key.toString(), value as Object?),
        ),
        platformKey: _feedPlatformKey,
      );
      if (release.version.isEmpty) {
        throw const UpdateException('更新服务缺少版本号');
      }
      if (isNewerVersion(release.version, AppInfo.version)) {
        newest = release;
      }
    } else if (rawRelease != null) {
      throw const UpdateException('更新服务返回了无法识别的版本信息');
    }
    final announcements = _parseAnnouncements(root);
    AppLogger.instance.info(
      'update',
      'Self-hosted update feed via ${uri.host}: '
          'release=${newest?.version ?? 'none'}, '
          'announcements=${announcements.length}',
    );
    return UpdateCheckResult(release: newest, announcements: announcements);
  }

  /// The fallback feed is the existing GitHub Releases API, including its
  /// mainland mirrors. A reachable api.github.com stays the trusted path.
  Future<AppRelease?> _checkGitHub() async {
    UpdateException? failure;
    for (final candidate in _releaseCandidates()) {
      try {
        final response = await _dio.getUri<Object?>(
          Uri.parse(candidate),
          options: Options(
            responseType: ResponseType.json,
            receiveTimeout: const Duration(seconds: 20),
          ),
        );
        final status = response.statusCode ?? 0;
        if (status != 200) {
          failure = _statusFailure(status);
          AppLogger.instance.warn(
            'update',
            'Update check via ${_hostOf(candidate)} returned HTTP $status',
          );
          continue;
        }
        final data = response.data;
        if (data is! List) {
          failure = const UpdateException('更新服务返回了无法识别的数据');
          continue;
        }
        AppLogger.instance.info('update', 'Update check via $candidate');
        return _newestRelease(data);
      } on DioException catch (error, stack) {
        AppLogger.instance.warn(
          'update',
          'Update check failed via ${_hostOf(candidate)}',
          error: error,
          stackTrace: stack,
        );
        failure = UpdateException('暂时无法检查更新', detail: _networkDetail(error));
      }
    }
    throw failure ?? const UpdateException('暂时无法检查更新');
  }

  List<AppAnnouncement> _parseAnnouncements(Map<String, Object?> root) {
    final raw = root['announcements'] ?? root['announcement'];
    if (raw == null) return const [];
    final entries = raw is List ? raw : [raw];
    final result = <AppAnnouncement>[];
    for (final entry in entries.whereType<Map>()) {
      final parsed = AppAnnouncement.tryParse(
        entry.map((key, value) => MapEntry(key.toString(), value as Object?)),
      );
      if (parsed != null) result.add(parsed);
    }
    return result;
  }

  /// Direct API first, then mirrors.
  ///
  /// A reachable api.github.com is the trusted path: the release JSON (and the
  /// SHA-256 in it) comes straight from GitHub. Only users whose network
  /// blocks GitHub fall through to the proxy, which keeps third-party mirrors
  /// out of the trust path whenever it can be avoided.
  List<String> _releaseCandidates() {
    final direct = _releasesUri.toString();
    final mirrors = _releaseMirrorPrefixes ?? const <String>[];
    final proxied =
        _releaseMirrorPrefixes == null && GithubMirrors.isApiUrl(_releasesUri)
        ? GithubMirrors.apiCandidates(_releasesUri)
        : [for (final prefix in mirrors) '$prefix$direct'];
    return [direct, ...proxied];
  }

  AppRelease? _newestRelease(List data) {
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

  UpdateException _statusFailure(int status) {
    if (status == 403 || status == 429) {
      return const UpdateException(
        '暂时无法检查更新',
        detail: 'GitHub 请求过于频繁或当前网络受限，请稍后再试',
      );
    }
    return UpdateException('暂时无法检查更新', detail: 'GitHub 返回了 HTTP $status');
  }

  String _hostOf(String url) {
    try {
      return Uri.parse(url).host;
    } catch (_) {
      return url;
    }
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

    // A `.part` suffix keeps a cancelled or failed transfer from looking like
    // an installer, and it is what the mirrors resume from.
    final partial = File('${target.path}.part');
    final candidates = await _downloadCandidatesBySpeed(
      _downloadCandidates(release),
    );

    UpdateException? lastError;
    // A checksum/size failure is far more actionable than "some mirror did not
    // answer", so it wins when every candidate failed.
    UpdateException? validationError;
    for (final url in candidates) {
      try {
        await _streamToFile(
          url,
          partial,
          expectedSize: release.assetSize,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
        await _validate(partial, expectedSize: release.assetSize);
        await _verifyDigest(partial, release);
        if (await target.exists()) await target.delete();
        await partial.rename(target.path);
        return target.path;
      } on DioException catch (error, stack) {
        if (CancelToken.isCancel(error)) {
          // Keep the bytes so the next attempt resumes instead of restarting.
          rethrow;
        }
        AppLogger.instance.warn(
          'update',
          'Installer download failed via ${_hostOf(url)}',
          error: error,
          stackTrace: stack,
        );
        lastError = UpdateException('下载安装包失败', detail: _networkDetail(error));
      } on UpdateException catch (error, stack) {
        AppLogger.instance.warn(
          'update',
          'Installer validation failed via ${_hostOf(url)}',
          error: error,
          stackTrace: stack,
        );
        lastError = error;
        validationError ??= error;
      }
    }
    throw validationError ?? lastError ?? const UpdateException('下载安装包失败');
  }

  /// Mirrors first (they are measured), direct last.
  List<String> _downloadCandidates(AppRelease release) {
    final direct = release.downloadUrl;
    final mirrors = _downloadMirrorPrefixes;
    final proxied = mirrors != null
        ? [for (final prefix in mirrors) '$prefix$direct']
        : GithubMirrors.downloadCandidates(direct);
    // Downloads keep mirrors first: the speed probe only ranks what it is
    // given, and a direct download from a blocked network would stall.
    return [...proxied, direct];
  }

  /// Streams [url] into [partial], resuming when the mirror honours `Range`.
  Future<void> _streamToFile(
    String url,
    File partial, {
    required int expectedSize,
    UpdateProgress? onProgress,
    CancelToken? cancelToken,
  }) async {
    var existing = await partial.exists() ? await partial.length() : 0;
    if (expectedSize > 0 && existing > expectedSize) {
      await partial.delete();
      existing = 0;
    }
    Response<ResponseBody> response;
    try {
      response = await _dio.get<ResponseBody>(
        url,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: true,
          headers: {if (existing > 0) 'range': 'bytes=$existing-'},
          receiveTimeout: const Duration(minutes: 30),
        ),
        cancelToken: cancelToken,
      );
    } on DioException catch (error) {
      if (error.response?.statusCode == 416 && existing > 0) {
        // The partial file no longer matches the asset: start over.
        await partial.delete();
        return _streamToFile(
          url,
          partial,
          expectedSize: expectedSize,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
      }
      rethrow;
    }
    final body = response.data;
    if (body == null) throw const UpdateException('下载响应为空');

    int? total;
    if (response.statusCode == 206 && existing > 0) {
      final range = response.headers.value('content-range');
      total = int.tryParse(
        RegExp(r'/(\d+)\s*$').firstMatch(range ?? '')?.group(1) ?? '',
      );
    } else {
      existing = 0;
      total = int.tryParse(
        response.headers.value(Headers.contentLengthHeader) ?? '',
      );
    }
    final totalBytes = (total ?? 0) > 0 ? total! : expectedSize;

    final sink = partial.openWrite(
      mode: existing > 0 ? FileMode.append : FileMode.write,
    );
    var received = existing;
    final stopwatch = Stopwatch()..start();
    try {
      await for (final chunk in body.stream) {
        sink.add(chunk);
        received += chunk.length;
        final seconds = stopwatch.elapsedMilliseconds / 1000;
        final speed = seconds > 0
            ? (received - existing) / seconds / 1048576
            : 0.0;
        onProgress?.call(
          totalBytes > 0 ? received / totalBytes : 0.0,
          speed,
          received,
          totalBytes,
        );
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
  }

  /// Measures each candidate with a short range request and downloads from the
  /// fastest one. Speeds on these mirrors differ by more than an order of
  /// magnitude, and the order changes between runs, so a fixed list would
  /// regularly pick a 5 KB/s mirror over a 200 KB/s one.
  Future<List<String>> _downloadCandidatesBySpeed(List<String> urls) async {
    if (urls.length < 2) return urls;
    final measured = await Future.wait(urls.map(_measure));
    final ranked = measured.whereType<_MirrorSpeed>().toList()
      ..sort((a, b) => b.bytesPerSecond.compareTo(a.bytesPerSecond));
    if (ranked.isEmpty) return urls;
    final rankedUrls = ranked.map((m) => m.url).toList();
    return [...rankedUrls, ...urls.where((url) => !rankedUrls.contains(url))];
  }

  Future<_MirrorSpeed?> _measure(String url) async {
    const sampleBytes = 192 * 1024;
    final stopwatch = Stopwatch()..start();
    final probeCancel = CancelToken();
    var received = 0;
    try {
      final response = await _dio.get<ResponseBody>(
        url,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: true,
          headers: const {'range': 'bytes=0-262143'},
          receiveTimeout: const Duration(seconds: 6),
        ),
        cancelToken: probeCancel,
      );
      await for (final chunk in response.data!.stream) {
        received += chunk.length;
        if (received >= sampleBytes || stopwatch.elapsedMilliseconds > 6000) {
          break;
        }
      }
      if (received == 0 || stopwatch.elapsedMilliseconds == 0) return null;
      return _MirrorSpeed(
        url,
        received / (stopwatch.elapsedMilliseconds / 1000),
      );
    } catch (_) {
      return null;
    } finally {
      try {
        probeCancel.cancel();
      } catch (_) {}
    }
  }

  Future<void> _verifyDigest(File file, AppRelease release) async {
    final expected = release.assetDigest;
    if (expected.isEmpty) return;
    final actual = (await sha256.bind(file.openRead()).first).toString();
    if (actual == expected) return;
    // A mirror served different bytes (or the transfer was corrupted); discard
    // so the next attempt starts clean instead of resuming into garbage.
    if (await file.exists()) await file.delete();
    throw UpdateException('安装包校验失败', detail: 'SHA-256 与发布记录不一致，已丢弃重新下载');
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
      // A mirror can answer with its own error page; drop it so the next
      // attempt does not resume from HTML.
      await file.delete();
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

  static String _networkDetail(DioException error, {String target = 'GitHub'}) {
    final status = error.response?.statusCode;
    if (status != null) return 'HTTP $status';
    return switch (error.type) {
      DioExceptionType.connectionTimeout => '连接 $target 超时',
      DioExceptionType.sendTimeout => '发送请求超时',
      DioExceptionType.receiveTimeout => '$target 响应超时',
      DioExceptionType.transformTimeout => '解析 $target 响应超时',
      DioExceptionType.connectionError => '当前网络无法访问 $target，可以稍后再试或检查代理设置',
      DioExceptionType.badCertificate => 'HTTPS 证书校验失败',
      DioExceptionType.cancel => '请求已取消',
      DioExceptionType.badResponse => '$target 返回了异常响应',
      DioExceptionType.unknown => '当前网络无法访问 $target，可以稍后再试或检查代理设置',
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

class _MirrorSpeed {
  const _MirrorSpeed(this.url, this.bytesPerSecond);

  final String url;
  final double bytesPerSecond;
}
