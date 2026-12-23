// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:path/path.dart' as p;

import '../../core/logger.dart';
import '../../core/network_logging.dart';
import '../../core/platform_info.dart';
import '../../domain/app_settings.dart';
import 'whisper_bundle.dart';
import 'whisper_cuda.dart';
import 'whisper_model_manifest.dart';
import 'whisper_release_feed.dart';

class MediaModelDownloadException implements Exception {
  const MediaModelDownloadException(this.message);

  final String message;

  @override
  String toString() => message;
}

enum MediaTool { ffmpeg, ytDlp, whisper }

class MediaToolInfo {
  const MediaToolInfo({
    required this.tool,
    this.path,
    this.version,
    this.managed = false,
    this.cuda = false,
  });

  final MediaTool tool;
  final String? path;
  final String? version;
  final bool managed;

  /// True when this path is the optional CUDA build instead of the bundled CPU
  /// runtime. Only Windows can report it.
  final bool cuda;

  bool get available => path != null;

  String get label => switch (tool) {
    MediaTool.ffmpeg => 'FFmpeg',
    MediaTool.ytDlp => 'yt-dlp',
    MediaTool.whisper => 'whisper.cpp',
  };
}

class MediaModelInfo {
  const MediaModelInfo({
    required this.tier,
    required this.path,
    required this.size,
  });

  final String tier;
  final String path;
  final int size;

  bool get available => File(path).existsSync();
}

class MediaProgress {
  const MediaProgress({
    required this.stage,
    required this.message,
    this.fraction,
  });

  final String stage;
  final String message;
  final double? fraction;
}

/// Discovers and installs the native media toolchain. The manager prefers an
/// app-managed copy, then PATH, then common package-manager locations. Missing
/// tools are installed with brew/winget when possible; otherwise it downloads a
/// verified release asset directly.
class MediaToolManager {
  MediaToolManager({required this.rootDirectory, required this.settings});

  final Directory rootDirectory;
  final AppSettings Function() settings;
  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(minutes: 30),
      followRedirects: true,
    ),
  )..interceptors.add(appNetworkLogger('media-tools'));

  Dio? _fallbackModelDio;

  Dio get _insecureModelDio =>
      _fallbackModelDio ??= _createModelDio(insecure: true);

  Dio _createModelDio({required bool insecure}) {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(minutes: 30),
        followRedirects: true,
      ),
    );
    if (insecure) {
      dio.httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () {
          final client = HttpClient()
            ..connectionTimeout = const Duration(seconds: 20)
            ..badCertificateCallback = (certificate, host, port) {
              // Only Hugging Face endpoints may use the checksum fallback.
              return host == 'hf-mirror.com' ||
                  host.endsWith('.hf-mirror.com') ||
                  host == 'huggingface.co' ||
                  host.endsWith('.huggingface.co') ||
                  host.endsWith('.hf.co');
            };
          return client;
        },
      );
    }
    dio.interceptors.add(appNetworkLogger('media-model'));
    return dio;
  }

  final Map<MediaTool, MediaToolInfo> _tools = {};

  Map<MediaTool, MediaToolInfo> get tools => Map.unmodifiable(_tools);

  /// Version shipped inside the app for this build, and whether the installed
  /// copy is older than it.
  String? _bundledWhisperVersion;
  bool _whisperUpdateAvailable = false;

  String? get bundledWhisperVersion => _bundledWhisperVersion;
  bool get whisperUpdateAvailable => _whisperUpdateAvailable;

  Directory get toolsDirectory =>
      Directory(p.join(rootDirectory.path, 'media_tools'));

  File get _statusFile => File(p.join(toolsDirectory.path, 'status.json'));
  Directory get modelsDirectory =>
      Directory(p.join(rootDirectory.path, 'whisper_models'));

  String get _exeSuffix => Platform.isWindows ? '.exe' : '';

  /// Returns the last known toolchain state. The result is cached in memory and
  /// on disk because probing every binary starts several short-lived processes
  /// and made the import screen flash "未安装" until those probes finished.
  ///
  /// Pass [force] from the manual "重新检查" action. Otherwise an installed
  /// tool that disappears externally is only noticed after a manual refresh or
  /// a reinstall, which is the deliberate tradeoff for an instant page.
  Future<Map<MediaTool, MediaToolInfo>> detect({bool force = false}) async {
    if (!force && _tools.length == MediaTool.values.length) {
      await _refreshBundledVersion();
      return tools;
    }
    if (!force && await _restoreStatus()) {
      await _refreshBundledVersion();
      return tools;
    }
    for (final tool in MediaTool.values) {
      _tools[tool] = await _detect(tool);
    }
    await _persistStatus();
    await _refreshBundledVersion();
    return tools;
  }

  Future<void> _refreshBundledVersion() async {
    _bundledWhisperVersion = await WhisperBundle.version();
    final current = _tools[MediaTool.whisper]?.version;
    _whisperUpdateAvailable =
        _bundledWhisperVersion != null &&
        current != null &&
        _compareVersions(current, _bundledWhisperVersion!) < 0;
  }

  static List<int>? _parseVersion(String text) {
    final match = RegExp(r'(\d+)\.(\d+)\.(\d+)').firstMatch(text);
    if (match == null) return null;
    return [
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
    ];
  }

  static int _compareVersions(String a, String b) {
    final left = _parseVersion(a);
    final right = _parseVersion(b);
    if (left == null || right == null) return 0;
    for (var i = 0; i < 3; i++) {
      if (left[i] != right[i]) return left[i].compareTo(right[i]);
    }
    return 0;
  }

  Future<bool> _restoreStatus() async {
    try {
      if (!await _statusFile.exists()) return false;
      final decoded = jsonDecode(await _statusFile.readAsString());
      if (decoded is! Map || decoded['version'] != 1) return false;
      final raw = decoded['tools'];
      if (raw is! Map) return false;
      final restored = <MediaTool, MediaToolInfo>{};
      for (final tool in MediaTool.values) {
        final entry = raw[tool.name];
        if (entry is! Map) return false;
        final path = entry['path']?.toString();
        // A cheap existence check catches app-managed tools removed by hand
        // without paying for a full version probe.
        if (path != null && path.isNotEmpty && !File(path).existsSync()) {
          return false;
        }
        restored[tool] = MediaToolInfo(
          tool: tool,
          path: path == null || path.isEmpty ? null : path,
          version: entry['version']?.toString(),
          managed: entry['managed'] == true,
        );
      }
      _tools
        ..clear()
        ..addAll(restored);
      return true;
    } catch (error) {
      AppLogger.instance.debug(
        'media-tools',
        'Failed to read tool status cache: $error',
      );
      return false;
    }
  }

  Future<void> _persistStatus() async {
    try {
      await toolsDirectory.create(recursive: true);
      await _statusFile.writeAsString(
        jsonEncode({
          'version': 1,
          'checkedAt': DateTime.now().toIso8601String(),
          'tools': {
            for (final tool in MediaTool.values)
              tool.name: {
                'path': _tools[tool]?.path,
                'version': _tools[tool]?.version,
                'managed': _tools[tool]?.managed ?? false,
              },
          },
        }),
        flush: true,
      );
    } catch (error) {
      AppLogger.instance.warn(
        'media-tools',
        'Failed to persist tool status cache',
        error: error,
      );
    }
  }

  Future<MediaToolInfo> _detect(MediaTool tool) async {
    if (tool == MediaTool.whisper &&
        Platform.isWindows &&
        settings().mediaGpu &&
        cudaInstalled) {
      return MediaToolInfo(
        tool: tool,
        path: _cudaWhisperBinary.path,
        managed: true,
        cuda: true,
        version: await _version(tool, _cudaWhisperBinary.path),
      );
    }
    final managedPath = _managedPath(tool);
    if (managedPath != null && File(managedPath).existsSync()) {
      return MediaToolInfo(
        tool: tool,
        path: managedPath,
        managed: true,
        version: await _version(tool, managedPath),
      );
    }
    final legacyPath = _legacyPath(tool);
    if (legacyPath != null && File(legacyPath).existsSync()) {
      return MediaToolInfo(
        tool: tool,
        path: legacyPath,
        managed: true,
        version: await _version(tool, legacyPath),
      );
    }
    final path = await _which(_binaryName(tool));
    if (path != null) {
      return MediaToolInfo(
        tool: tool,
        path: path,
        version: await _version(tool, path),
      );
    }
    return MediaToolInfo(tool: tool);
  }

  Directory get cudaDirectory =>
      Directory(p.join(toolsDirectory.path, 'whisper-cuda'));

  File get _cudaWhisperBinary =>
      File(p.join(cudaDirectory.path, 'whisper-cli$_exeSuffix'));

  bool get cudaInstalled => _cudaWhisperBinary.existsSync();

  String? _managedPath(MediaTool tool) {
    final base = toolsDirectory.path;
    return switch (tool) {
      MediaTool.ffmpeg => p.join(base, 'ffmpeg', 'ffmpeg$_exeSuffix'),
      MediaTool.ytDlp => p.join(base, 'yt-dlp', 'yt-dlp$_exeSuffix'),
      MediaTool.whisper => p.join(base, 'whisper', 'whisper-cli$_exeSuffix'),
    };
  }

  /// OpenNote 2.x kept tools in `<support>/tools/<name>/`. Reuse them in place
  /// so users do not re-download hundreds of megabytes after upgrading.
  String? _legacyPath(MediaTool tool) {
    final base = p.join(rootDirectory.path, 'tools');
    return switch (tool) {
      MediaTool.ffmpeg => p.join(base, 'ffmpeg', 'ffmpeg$_exeSuffix'),
      MediaTool.ytDlp => p.join(base, 'yt-dlp', 'yt-dlp$_exeSuffix'),
      MediaTool.whisper => p.join(base, 'whisper', 'whisper-cli$_exeSuffix'),
    };
  }

  String _binaryName(MediaTool tool) => switch (tool) {
    MediaTool.ffmpeg => 'ffmpeg',
    MediaTool.ytDlp => 'yt-dlp',
    MediaTool.whisper => 'whisper-cli',
  };

  Future<String?> _which(String binary) async {
    try {
      final result = await Process.run(Platform.isWindows ? 'where' : 'which', [
        binary,
      ], runInShell: true).timeout(const Duration(seconds: 5));
      if (result.exitCode != 0) return null;
      final path = result.stdout.toString().trim().split('\n').first.trim();
      return path.isEmpty ? null : path;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _version(MediaTool tool, String path) async {
    try {
      final args = switch (tool) {
        MediaTool.ffmpeg => ['-version'],
        MediaTool.ytDlp => ['--version'],
        MediaTool.whisper => ['--version'],
      };
      final environment = Map<String, String>.from(Platform.environment);
      if (tool == MediaTool.whisper) {
        environment['DYLD_LIBRARY_PATH'] = p.dirname(path);
      }
      final result = await Process.run(
        path,
        args,
        workingDirectory: p.dirname(path),
        environment: environment,
      ).timeout(const Duration(seconds: 8));
      final text = '${result.stdout}\n${result.stderr}';
      final line = text
          .split('\n')
          .firstWhere((line) => line.trim().isNotEmpty, orElse: () => '')
          .trim();
      if (line.isEmpty) return null;
      if (tool == MediaTool.whisper &&
          line.toLowerCase().startsWith('usage:')) {
        return 'whisper.cpp';
      }
      return line;
    } catch (_) {
      return null;
    }
  }

  Future<void> ensureAll({
    void Function(MediaProgress progress)? onProgress,
    bool autoInstall = true,
  }) async {
    await detect();
    for (final tool in MediaTool.values) {
      if (_tools[tool]!.available) continue;
      if (!autoInstall) continue;
      await install(tool, onProgress: onProgress);
    }
  }

  Future<MediaToolInfo> install(
    MediaTool tool, {
    void Function(MediaProgress progress)? onProgress,
  }) async {
    if (_tools.length != MediaTool.values.length) await detect();
    onProgress?.call(
      MediaProgress(
        stage: 'install',
        message: '正在安装 ${_label(tool)}…',
        fraction: 0.05,
      ),
    );
    AppLogger.instance.info('media-tools', 'Installing ${_label(tool)}');
    final installed =
        await _installBundled(tool, onProgress) ||
        await _tryPackageManager(tool, onProgress) ||
        await _downloadRelease(tool, onProgress);
    _tools[tool] = await _detect(tool);
    if (!_tools[tool]!.available) {
      throw StateError(
        installed
            ? '${_label(tool)} 安装后仍无法找到可执行文件'
            : '${_label(tool)} 安装失败，请检查网络后重试，或查看诊断日志',
      );
    }
    await _persistStatus();
    await _refreshBundledVersion();
    AppLogger.instance.info(
      'media-tools',
      '${_label(tool)} ready',
      data: {'path': _tools[tool]?.path, 'version': _tools[tool]?.version},
    );
    onProgress?.call(
      MediaProgress(
        stage: 'install',
        message: '${_label(tool)} 已就绪',
        fraction: 1,
      ),
    );
    return _tools[tool]!;
  }

  /// Uses the runtime that ships inside the app. This is the primary path on
  /// macOS (whisper.cpp publishes no macOS CLI binaries) and on Windows (no
  /// winget, no GitHub round-trip).
  Future<bool> _installBundled(
    MediaTool tool,
    void Function(MediaProgress progress)? onProgress,
  ) async {
    if (tool != MediaTool.whisper) return false;
    try {
      if (!await WhisperBundle.isAvailable()) {
        await _logWhisper('no bundled runtime in this build');
        return false;
      }
      onProgress?.call(
        const MediaProgress(
          stage: 'install',
          message: '正在解压内置 whisper.cpp…',
          fraction: 0.12,
        ),
      );
      final installed = await WhisperBundle.installInto(
        Directory(p.join(toolsDirectory.path, 'whisper')),
      );
      if (installed) {
        await _logWhisper('bundled runtime installed');
      }
      return installed;
    } catch (error, stack) {
      AppLogger.instance.warn(
        'whisper-install',
        'bundled runtime failed',
        error: error,
        stackTrace: stack,
      );
      await _logWhisper('bundled runtime failed: $error');
      return false;
    }
  }

  Future<bool> _tryPackageManager(
    MediaTool tool,
    void Function(MediaProgress progress)? onProgress,
  ) async {
    if (Platform.isMacOS) {
      final brew = await _which('brew');
      if (brew == null) return false;
      final package = switch (tool) {
        MediaTool.ffmpeg => 'ffmpeg',
        MediaTool.ytDlp => 'yt-dlp',
        MediaTool.whisper => 'whisper-cpp',
      };
      return _runInstaller(
        brew,
        ['install', package],
        onProgress,
        'brew install $package',
      );
    }
    if (Platform.isWindows) {
      final winget = await _which('winget');
      if (winget == null) {
        if (tool == MediaTool.whisper) {
          await _logWhisper('winget not found; falling back to GitHub release');
        }
        return false;
      }
      final package = switch (tool) {
        MediaTool.ffmpeg => 'Gyan.FFmpeg',
        MediaTool.ytDlp => 'yt-dlp.yt-dlp',
        MediaTool.whisper => 'ggerganov.whisper.cpp',
      };
      if (tool == MediaTool.whisper) {
        await _logWhisper('trying winget install $package');
      }
      final installed = await _runInstaller(
        winget,
        [
          'install',
          '--id',
          package,
          '--silent',
          '--accept-package-agreements',
          '--accept-source-agreements',
        ],
        onProgress,
        'winget install $package',
      );
      if (tool == MediaTool.whisper) {
        await _logWhisper('winget result: $installed');
      }
      return installed;
    }
    if (Platform.isLinux) {
      // Avoid sudo prompts from a GUI app; try a user-local package only when
      // the distro already grants passwordless package management.
      final apt = await _which('apt-get');
      if (apt == null) return false;
      final package = switch (tool) {
        MediaTool.ffmpeg => 'ffmpeg',
        MediaTool.ytDlp => 'yt-dlp',
        MediaTool.whisper => 'whisper.cpp',
      };
      return _runInstaller(
        'sudo',
        ['-n', apt, 'install', '-y', package],
        onProgress,
        'apt-get install $package',
      );
    }
    return false;
  }

  Future<bool> _runInstaller(
    String executable,
    List<String> args,
    void Function(MediaProgress progress)? onProgress,
    String label,
  ) async {
    onProgress?.call(
      MediaProgress(stage: 'install', message: '尝试 $label…', fraction: 0.1),
    );
    try {
      final process = await Process.start(
        executable,
        args,
        environment: {'HOMEBREW_NO_AUTO_UPDATE': '1'},
      );
      process.stdout.listen((data) {
        AppLogger.instance.debug('media-tools', utf8.decode(data).trim());
      });
      process.stderr.listen((data) {
        AppLogger.instance.debug('media-tools', utf8.decode(data).trim());
      });
      final code = await process.exitCode.timeout(const Duration(minutes: 20));
      return code == 0;
    } catch (error) {
      AppLogger.instance.warn('media-tools', 'Installer failed: $error');
      return false;
    }
  }

  Future<bool> _downloadRelease(
    MediaTool tool,
    void Function(MediaProgress progress)? onProgress,
  ) async {
    try {
      switch (tool) {
        case MediaTool.ytDlp:
          final asset = Platform.isWindows
              ? 'yt-dlp.exe'
              : Platform.isMacOS
              ? 'yt-dlp_macos'
              : 'yt-dlp_linux';
          final url =
              'https://github.com/yt-dlp/yt-dlp/releases/latest/download/$asset';
          final destination = File(_managedPath(MediaTool.ytDlp)!);
          await _download(
            url,
            destination,
            onProgress,
            label: 'yt-dlp',
            allowMirror: true,
          );
          await _makeExecutable(destination);
          return destination.existsSync();
        case MediaTool.ffmpeg:
          final suffix = _ffmpegSuffix();
          final url =
              'https://github.com/eugeneware/ffmpeg-static/releases/latest/download/ffmpeg-$suffix';
          final destination = File(_managedPath(MediaTool.ffmpeg)!);
          await _download(
            url,
            destination,
            onProgress,
            label: 'FFmpeg',
            allowMirror: true,
          );
          await _makeExecutable(destination);
          return destination.existsSync();
        case MediaTool.whisper:
          return _downloadWhisper(onProgress);
      }
    } catch (error) {
      AppLogger.instance.warn('media-tools', 'Download failed: $error');
      return false;
    }
  }

  Future<bool> _downloadWhisper(
    void Function(MediaProgress progress)? onProgress,
  ) async {
    if (Platform.isWindows) {
      // api.github.com is often unreachable from mainland networks while
      // github.com itself still works. The releases Atom feed lets Windows
      // find the nightly build without touching the API.
      if (await _installWhisperFromReleaseFeed(onProgress)) return true;
      await _logWhisper(
        'release feed produced no usable asset; falling back to GitHub API',
      );
    }

    final latest = await _getJson(
      'https://api.github.com/repos/ggml-org/whisper.cpp/releases/latest',
      allowMirror: true,
      logFailures: true,
    );
    await _logWhisper('latest tag: ${latest?['tag_name'] ?? 'unavailable'}');
    if (latest != null) {
      try {
        if (await _installWhisperRelease(latest, onProgress)) return true;
      } catch (error) {
        if (!Platform.isWindows) rethrow;
        await _logWhisper('latest release failed: $error');
      }
    }
    if (!Platform.isWindows) return false;

    // whisper.cpp's stable releases currently publish no assets. Windows
    // binaries live in the nightly b* releases, so scan recent releases for
    // the first one with a suitable win-x64 asset instead of giving up.
    await _logWhisper('stable release has no usable asset; scanning releases');
    final releases = await _getJsonList(
      'https://api.github.com/repos/ggml-org/whisper.cpp/releases?per_page=20',
      allowMirror: true,
      logFailures: true,
    );
    if (releases == null) {
      await _logWhisper('could not read release list');
      return false;
    }
    final latestTag = latest?['tag_name']?.toString();
    for (final release in releases) {
      final tag = release['tag_name']?.toString() ?? '';
      if (tag == latestTag || release['draft'] == true) continue;
      try {
        if (await _installWhisperRelease(release, onProgress)) return true;
      } catch (error) {
        await _logWhisper('release $tag failed: $error');
      }
    }
    await _logWhisper('no release provided a usable Windows whisper-cli');
    return false;
  }

  Future<bool> _installWhisperFromReleaseFeed(
    void Function(MediaProgress progress)? onProgress,
  ) async {
    final tags = await _getWhisperReleaseTags();
    if (tags == null || tags.isEmpty) {
      await _logWhisper('could not read release feed');
      return false;
    }
    await _logWhisper('release feed tags: ${tags.take(6).join(', ')}');
    final nightly = tags
        .where((tag) => RegExp(r'^b\d+$').hasMatch(tag))
        .take(3)
        .toList();
    if (nightly.isEmpty) {
      await _logWhisper('release feed has no nightly tag');
      return false;
    }
    for (final tag in nightly) {
      if (await _installWhisperTag(tag, onProgress)) return true;
    }
    return false;
  }

  Future<List<String>?> _getWhisperReleaseTags() async {
    const url = 'https://github.com/ggml-org/whisper.cpp/releases.atom';
    for (final candidate in _mirrors(url)) {
      final xml = await _getText(candidate);
      if (xml == null) continue;
      final tags = parseWhisperReleaseTags(xml);
      if (tags.isNotEmpty) {
        await _logWhisper('release feed via $candidate');
        return tags;
      }
      await _logWhisper('GET $candidate returned no release tags');
    }
    return null;
  }

  Future<bool> _installWhisperTag(
    String tag,
    void Function(MediaProgress progress)? onProgress,
  ) async {
    final assets = _isArm
        ? ['whisper-bin-arm64.zip', 'whisper-bin-x64.zip']
        : ['whisper-bin-x64.zip'];
    for (final asset in assets) {
      final url =
          'https://github.com/ggml-org/whisper.cpp/releases/download/'
          '$tag/$asset';
      final temp = File(p.join(toolsDirectory.path, 'whisper_download.tmp'));
      try {
        await _logWhisper('$tag: downloading $asset');
        await _download(
          url,
          temp,
          onProgress,
          label: 'whisper.cpp',
          allowMirror: true,
          validate: _looksLikeZip,
        );
        if (await _installWhisperArchive(temp, tag)) return true;
      } catch (error, stack) {
        AppLogger.instance.warn(
          'whisper-install',
          '$tag/$asset failed',
          error: error,
          stackTrace: stack,
        );
        await _logWhisper('$tag/$asset failed: $error');
      } finally {
        if (temp.existsSync()) {
          try {
            await temp.delete();
          } catch (_) {}
        }
      }
    }
    return false;
  }

  Future<bool> _installWhisperArchive(File archiveFile, String tag) async {
    final staging = Directory(
      p.join(toolsDirectory.path, 'whisper_extract.tmp'),
    );
    try {
      if (await staging.exists()) await staging.delete(recursive: true);
      await staging.create(recursive: true);
      final archive = ZipDecoder().decodeBytes(await archiveFile.readAsBytes());
      await _extractArchive(archive, staging);
      final binary =
          _findFile(staging, ['whisper-cli']) ?? _findFile(staging, ['main']);
      if (binary == null) {
        await _logWhisper('$tag: archive contains no whisper-cli/main');
        return false;
      }
      final target = File(_managedPath(MediaTool.whisper)!);
      await target.parent.create(recursive: true);
      if (Platform.isWindows) {
        await _copyWhisperRuntime(binary.parent, target.parent);
      } else if (binary.path != target.path) {
        await binary.copy(target.path);
      }
      await _makeExecutable(target);
      await _logWhisper('$tag: installed ${target.path}');
      return true;
    } catch (error, stack) {
      AppLogger.instance.warn(
        'whisper-install',
        '$tag: archive install failed',
        error: error,
        stackTrace: stack,
      );
      await _logWhisper('$tag: archive install failed: $error');
      return false;
    } finally {
      if (await staging.exists()) {
        try {
          await staging.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  Future<bool> _installWhisperRelease(
    Map<String, dynamic> release,
    void Function(MediaProgress progress)? onProgress,
  ) async {
    final tag = release['tag_name']?.toString() ?? 'unknown';
    final assets = (release['assets'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => e.map((k, v) => MapEntry(k.toString(), v)))
        .toList();
    if (assets.isEmpty) {
      await _logWhisper('$tag: no release assets');
      return false;
    }
    final names = assets.map((a) => a['name']?.toString() ?? '').toList();
    final selected = _pickWhisperAsset(names);
    if (selected == null) {
      await _logWhisper('$tag: no matching asset in $names');
      return false;
    }
    final asset = assets.firstWhere((a) => a['name'] == selected);
    final url = asset['browser_download_url']?.toString();
    if (url == null) {
      await _logWhisper('$tag: asset $selected has no download URL');
      return false;
    }
    await _logWhisper('$tag: downloading $selected');

    final temp = File(p.join(toolsDirectory.path, 'whisper_download.tmp'));
    await _download(
      url,
      temp,
      onProgress,
      label: 'whisper.cpp',
      allowMirror: true,
    );
    final destination = Directory(p.join(toolsDirectory.path, 'whisper'));
    await destination.create(recursive: true);
    if (selected.endsWith('.zip')) {
      final archive = ZipDecoder().decodeBytes(await temp.readAsBytes());
      await _extractArchive(archive, destination);
    } else {
      final bytes = GZipDecoder().decodeBytes(await temp.readAsBytes());
      final archive = TarDecoder().decodeBytes(bytes);
      await _extractArchive(archive, destination);
    }
    if (temp.existsSync()) await temp.delete();
    final binary =
        _findFile(destination, ['whisper-cli']) ??
        _findFile(destination, ['main']);
    if (binary == null) {
      await _logWhisper('$tag: archive contains no whisper-cli/main');
      return false;
    }
    final target = File(_managedPath(MediaTool.whisper)!);
    await target.parent.create(recursive: true);
    if (Platform.isWindows) {
      // The Windows zip keeps whisper-cli.exe next to whisper.dll and the
      // ggml runtime DLLs in a Release/ folder. Copy the whole runtime folder,
      // otherwise the exe is present but cannot load its DLLs.
      await _copyWhisperRuntime(binary.parent, target.parent);
    } else if (binary.path != target.path) {
      await binary.copy(target.path);
    }
    await _makeExecutable(target);
    await _logWhisper('$tag: installed ${target.path}');
    return true;
  }

  Future<bool> _looksLikeZip(File file) async {
    try {
      final handle = await file.open();
      try {
        final header = await handle.read(4);
        return header.length == 4 && header[0] == 0x50 && header[1] == 0x4B;
      } finally {
        await handle.close();
      }
    } catch (_) {
      return false;
    }
  }

  Future<void> _copyWhisperRuntime(Directory source, Directory target) async {
    await target.create(recursive: true);
    for (final entity in source.listSync()) {
      if (entity is! File) continue;
      final destination = File(p.join(target.path, p.basename(entity.path)));
      if (p.equals(entity.path, destination.path)) continue;
      await entity.copy(destination.path);
    }
  }

  File get _whisperLogFile =>
      File(p.join(toolsDirectory.path, 'whisper-install.log'));

  Future<void> _logWhisper(String message) async {
    AppLogger.instance.info('whisper-install', message);
    if (!Platform.isWindows) return;
    try {
      await toolsDirectory.create(recursive: true);
      await _whisperLogFile.writeAsString(
        '${DateTime.now().toIso8601String()} $message\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {
      // Diagnostics must never break the install path.
    }
  }

  String _ffmpegSuffix() {
    if (Platform.isWindows) return 'win32-x64';
    if (Platform.isMacOS) {
      return _isArm ? 'darwin-arm64' : 'darwin-x64';
    }
    return _isArm ? 'linux-arm64' : 'linux-x64';
  }

  bool get _isArm =>
      Abi.current() == Abi.macosArm64 ||
      Abi.current() == Abi.linuxArm64 ||
      Abi.current() == Abi.windowsArm64;

  String? _pickWhisperAsset(List<String> names) {
    final bad = RegExp(
      r'cuda|blas|win32|xcframework|adreno|cublas|vulkan|clblast|opencl|wasm|addon',
    );
    for (final name in names) {
      if (bad.hasMatch(name)) continue;
      if (Platform.isWindows) {
        if (!name.endsWith('.zip')) continue;
        if (_isArm ? name.contains('arm64') : name.contains('x64')) return name;
      } else if (Platform.isMacOS) {
        if (!name.contains('macos') && !name.contains('darwin')) continue;
        if (_isArm ? name.contains('arm64') : name.contains('x64')) return name;
      } else {
        if (!(name.contains('linux') || name.contains('ubuntu'))) continue;
        if (!name.endsWith('.tar.gz') && !name.endsWith('.tgz')) continue;
        if (_isArm ? name.contains('arm64') : name.contains('x64')) return name;
      }
    }
    return null;
  }

  Future<void> _extractArchive(Archive archive, Directory destination) async {
    for (final file in archive) {
      if (!file.isFile) continue;
      final name = file.name.replaceAll('\\', '/');
      if (name.startsWith('/') || name.contains('..')) continue;
      final out = File(p.join(destination.path, name));
      if (!p.isWithin(destination.path, out.path)) continue;
      await out.parent.create(recursive: true);
      await out.writeAsBytes(file.content as List<int>);
    }
  }

  File? _findFile(Directory root, List<String> names) {
    final expected = names
        .map((n) => Platform.isWindows ? '$n.exe' : n)
        .toSet();
    for (final entity in root.listSync(recursive: true)) {
      if (entity is File && expected.contains(p.basename(entity.path))) {
        return entity;
      }
    }
    return null;
  }

  Future<void> _makeExecutable(File file) async {
    if (Platform.isWindows) return;
    try {
      await Process.run('chmod', ['+x', file.path]);
    } catch (_) {}
  }

  Future<void> _download(
    String directUrl,
    File destination,
    void Function(MediaProgress progress)? onProgress, {
    required String label,
    bool allowMirror = false,
    Future<bool> Function(File file)? validate,
  }) async {
    final urls = allowMirror ? _mirrors(directUrl) : [directUrl];
    Object? lastError;
    for (final url in urls) {
      final stopwatch = Stopwatch()..start();
      try {
        await destination.parent.create(recursive: true);
        final temp = File('${destination.path}.part');
        await _downloadResumable(_dio, url, temp, label, onProgress);
        if (temp.existsSync()) {
          if (validate != null && !await validate(temp)) {
            await temp.delete();
            throw StateError('$label 下载内容无效');
          }
          if (destination.existsSync()) await destination.delete();
          await temp.rename(destination.path);
        }
        if (label == 'whisper.cpp' && destination.existsSync()) {
          final seconds = stopwatch.elapsedMilliseconds / 1000;
          final bytes = await destination.length();
          final speed = seconds > 0 ? bytes / seconds / 1024 / 1024 : 0;
          await _logWhisper(
            'downloaded from $url in ${seconds.toStringAsFixed(1)}s '
            '(${speed.toStringAsFixed(2)} MiB/s)',
          );
        }
        return;
      } catch (error, stack) {
        lastError = error;
        AppLogger.instance.warn(
          'media-tools',
          'Download failed $url',
          error: error,
          stackTrace: stack,
        );
        if (label == 'whisper.cpp') {
          await _logWhisper('$url failed: $error');
        }
      }
    }
    throw StateError('$label 下载失败：$lastError');
  }

  /// Streams [url] into [temp], resuming from the existing bytes when the
  /// server honours `Range`. Large assets (the CUDA pack is several hundred
  /// megabytes) otherwise restart from zero after any network hiccup.
  Future<void> _downloadResumable(
    Dio client,
    String url,
    File temp,
    String label,
    void Function(MediaProgress progress)? onProgress, {
    CancelToken? cancelToken,
  }) async {
    var existing = temp.existsSync() ? await temp.length() : 0;
    var response = await client.get<ResponseBody>(
      url,
      options: Options(
        responseType: ResponseType.stream,
        followRedirects: true,
        headers: {if (existing > 0) 'range': 'bytes=$existing-'},
        receiveTimeout: const Duration(minutes: 30),
      ),
      cancelToken: cancelToken,
    );
    if (response.statusCode == 416 && existing > 0) {
      // The partial file no longer matches the remote asset; start over.
      await temp.delete();
      existing = 0;
      response = await client.get<ResponseBody>(
        url,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: true,
          receiveTimeout: const Duration(minutes: 30),
        ),
        cancelToken: cancelToken,
      );
    }
    final body = response.data;
    if (body == null) throw StateError('$label 下载响应为空');

    int? total;
    if (response.statusCode == 206 && existing > 0) {
      final range = response.headers.value('content-range');
      final match = RegExp(r'/(\d+)\s*$').firstMatch(range ?? '');
      total = int.tryParse(match?.group(1) ?? '');
    } else {
      existing = 0;
      total = int.tryParse(
        response.headers.value(Headers.contentLengthHeader) ?? '',
      );
    }

    final sink = temp.openWrite(
      mode: existing > 0 ? FileMode.append : FileMode.write,
    );
    var received = existing;
    try {
      await for (final chunk in body.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total != null && total > 0) {
          onProgress?.call(
            MediaProgress(
              stage: 'download',
              message:
                  '下载 $label… ${(received / total * 100).toStringAsFixed(0)}%',
              fraction: (received / total).clamp(0, 1),
            ),
          );
        } else {
          onProgress?.call(
            MediaProgress(
              stage: 'download',
              message:
                  '下载 $label… ${(received / 1048576).toStringAsFixed(1)} MB',
            ),
          );
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
  }

  List<String> _mirrors(String directUrl) {
    if (directUrl.startsWith('https://github.com/') ||
        directUrl.endsWith('.githubusercontent.com')) {
      return ['https://gh-proxy.com/$directUrl', directUrl];
    }
    if (directUrl.startsWith('https://api.github.com/')) {
      return ['https://gh-proxy.com/$directUrl', directUrl];
    }
    return [directUrl];
  }

  Future<List<Map<String, dynamic>>?> _getJsonList(
    String url, {
    bool allowMirror = false,
    bool logFailures = false,
  }) async {
    for (final candidate in allowMirror ? _mirrors(url) : [url]) {
      try {
        final response = await _dio.get<Object?>(
          candidate,
          options: Options(headers: {'User-Agent': 'OpenNote'}),
        );
        final data = response.data;
        if (data is List) {
          return data
              .whereType<Map>()
              .map((e) => e.map((k, v) => MapEntry(k.toString(), v)))
              .toList();
        }
      } catch (error) {
        if (logFailures) await _logRequestFailure(candidate, error);
      }
    }
    return null;
  }

  Future<Map<String, dynamic>?> _getJson(
    String url, {
    bool allowMirror = false,
    bool logFailures = false,
  }) async {
    for (final candidate in allowMirror ? _mirrors(url) : [url]) {
      try {
        final response = await _dio.get<Object?>(
          candidate,
          options: Options(headers: {'User-Agent': 'OpenNote'}),
        );
        final data = response.data;
        if (data is Map) {
          return data.map((k, v) => MapEntry(k.toString(), v));
        }
      } catch (error) {
        if (logFailures) await _logRequestFailure(candidate, error);
      }
    }
    return null;
  }

  Future<String?> _getText(String url) async {
    try {
      final response = await _dio.get<String>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          headers: {'User-Agent': 'OpenNote'},
        ),
      );
      final data = response.data;
      if (data != null && data.trim().isNotEmpty) return data;
    } catch (error) {
      await _logRequestFailure(url, error);
    }
    return null;
  }

  Future<void> _logRequestFailure(String url, Object error) async {
    final status = error is DioException ? error.response?.statusCode : null;
    await _logWhisper(
      'GET $url failed${status == null ? '' : ' (HTTP $status)'}: $error',
    );
  }

  Future<MediaModelInfo> model(String tier) async {
    await modelsDirectory.create(recursive: true);
    final fileName = 'ggml-$tier.bin';
    final path = p.join(modelsDirectory.path, fileName);
    return MediaModelInfo(
      tier: tier,
      path: path,
      size: File(path).existsSync() ? await File(path).length() : 0,
    );
  }

  CancelToken? _modelCancelToken;

  /// Stops an in-flight model download. The partial `.part` file is kept so the
  /// next attempt resumes instead of starting over.
  void cancelModelDownload() {
    final token = _modelCancelToken;
    if (token != null && !token.isCancelled) {
      token.cancel('用户取消');
    }
  }

  Future<String> downloadModel(
    String tier, {
    void Function(MediaProgress progress)? onProgress,
  }) async {
    final spec = whisperModelSpec(tier);
    if (spec == null) {
      throw StateError('不支持的 Whisper 模型：$tier');
    }
    await modelsDirectory.create(recursive: true);
    final destination = File(p.join(modelsDirectory.path, spec.fileName));
    final existingSize = destination.existsSync()
        ? await destination.length()
        : 0;
    if (existingSize == spec.bytes) {
      AppLogger.instance.debug(
        'media-model',
        'Using cached model',
        data: {'tier': tier, 'bytes': existingSize},
      );
      return destination.path;
    }
    if (existingSize > 0) {
      try {
        await destination.delete();
      } catch (_) {}
    }

    // AI快站 is consistently the fastest mirror on mainland networks; hf-mirror
    // and Hugging Face stay as fallbacks.
    final urls = [
      for (final host in ['aifasthub.com', 'hf-mirror.com', 'huggingface.co'])
        'https://$host/ggerganov/whisper.cpp/resolve/main/${spec.fileName}',
    ];
    final token = _modelCancelToken = CancelToken();
    try {
      for (final url in urls) {
        if (token.isCancelled) throw StateError('已取消');
        try {
          await _downloadModelFile(
            url,
            destination,
            spec,
            onProgress,
            cancelToken: token,
          );
          if (token.isCancelled) throw StateError('已取消');
          await _prewarmWhisper(destination.path, onProgress);
          return destination.path;
        } catch (error, stack) {
          if (token.isCancelled) throw StateError('已取消');
          AppLogger.instance.warn(
            'media-model',
            'Model download failed',
            error: error,
            stackTrace: stack,
            data: {'url': url, 'tier': tier},
          );
          if (!_isCertificateError(error)) continue;

          // Some Windows networks present an incomplete or intercepted TLS
          // chain for the Hugging Face mirrors. Retry once without certificate
          // verification, then require the pinned SHA-256 to match.
          AppLogger.instance.warn(
            'media-model',
            'TLS verification failed; retrying with checksum fallback',
            data: {'url': url, 'tier': tier},
          );
          try {
            await _downloadModelFile(
              url,
              destination,
              spec,
              onProgress,
              dio: _insecureModelDio,
              insecure: true,
              cancelToken: token,
            );
            if (token.isCancelled) throw StateError('已取消');
            await _prewarmWhisper(destination.path, onProgress);
            return destination.path;
          } catch (fallbackError, fallbackStack) {
            if (token.isCancelled) throw StateError('已取消');
            AppLogger.instance.warn(
              'media-model',
              'Checksum fallback failed',
              error: fallbackError,
              stackTrace: fallbackStack,
              data: {'url': url, 'tier': tier},
            );
          }
        }
      }
      final logPath = AppLogger.instance.logFilePath;
      throw MediaModelDownloadException(
        '模型下载失败，请检查网络或代理后重试。'
        '${logPath == null ? '' : '\n详细日志：$logPath'}',
      );
    } finally {
      if (identical(_modelCancelToken, token)) _modelCancelToken = null;
    }
  }

  /// Imports a `ggml-*.bin` the user obtained by other means (browser, aria2,
  /// another machine). Size and SHA-256 are verified before anything replaces
  /// the installed model.
  Future<String> importModelFile(
    File source,
    String tier, {
    void Function(MediaProgress progress)? onProgress,
  }) async {
    final spec = whisperModelSpec(tier);
    if (spec == null) {
      throw StateError('不支持的 Whisper 模型：$tier');
    }
    if (!source.existsSync()) {
      throw StateError('找不到模型文件');
    }
    final length = await source.length();
    if (length != spec.bytes) {
      throw StateError('模型大小不匹配：$length / ${spec.bytes}');
    }
    onProgress?.call(
      const MediaProgress(
        stage: 'model',
        message: '正在校验模型文件…',
        fraction: 0.5,
      ),
    );
    final digest = await sha256.bind(source.openRead()).first;
    if (digest.toString() != spec.sha256) {
      throw StateError('模型 SHA-256 校验失败');
    }
    await modelsDirectory.create(recursive: true);
    final destination = File(p.join(modelsDirectory.path, spec.fileName));
    final temp = File('${destination.path}.import');
    await source.copy(temp.path);
    if (destination.existsSync()) await destination.delete();
    await temp.rename(destination.path);
    AppLogger.instance.info(
      'media-model',
      'Model imported',
      data: {'tier': tier, 'bytes': length, 'from': source.path},
    );
    onProgress?.call(
      const MediaProgress(
        stage: 'model',
        message: '模型已导入',
        fraction: 1,
      ),
    );
    return destination.path;
  }

  /// Runs a single silent inference so Metal compiles its kernels (about a
  /// minute on the first run) while the UI can still show progress, instead of
  /// making the user's first transcription look stuck. Best effort: a failure
  /// here must never fail the model download.
  Future<void> _prewarmWhisper(
    String modelPath,
    void Function(MediaProgress progress)? onProgress,
  ) async {
    final whisper = _tools[MediaTool.whisper]?.path;
    if (whisper == null) return;
    final wav = File(p.join(modelsDirectory.path, '.prewarm.wav'));
    try {
      onProgress?.call(
        const MediaProgress(
          stage: 'model',
          message: '正在预热加速内核，首次可能需要一分钟…',
          fraction: 1,
        ),
      );
      await wav.writeAsBytes(_silentWav(), flush: true);
      final stopwatch = Stopwatch()..start();
      final process = await Process.start(
        whisper,
        ['-m', modelPath, '-f', wav.path, '-np', '-nt', '-l', 'zh'],
        workingDirectory: p.dirname(whisper),
        environment: {
          ...Platform.environment,
          if (!Platform.isWindows)
            'DYLD_LIBRARY_PATH': p.dirname(whisper),
        },
      );
      process.stdout.drain<void>();
      process.stderr.drain<void>();
      final code = await process.exitCode.timeout(const Duration(minutes: 4));
      AppLogger.instance.info(
        'whisper-install',
        'Warmup finished',
        data: {'exitCode': code, 'ms': stopwatch.elapsedMilliseconds},
      );
    } catch (error, stack) {
      AppLogger.instance.warn(
        'whisper-install',
        'Warmup failed',
        error: error,
        stackTrace: stack,
      );
    } finally {
      try {
        if (wav.existsSync()) await wav.delete();
      } catch (_) {}
    }
  }

  /// 1s of 16 kHz mono 16-bit silence, the cheapest input that still exercises
  /// the encoder/decoder and compiles the Metal kernels.
  List<int> _silentWav() {
    const sampleRate = 16000;
    const samples = sampleRate;
    final dataSize = samples * 2;
    final bytes = ByteData(44 + dataSize);
    void ascii(int offset, String value) {
      for (var i = 0; i < value.length; i++) {
        bytes.setUint8(offset + i, value.codeUnitAt(i));
      }
    }

    ascii(0, 'RIFF');
    bytes.setUint32(4, 36 + dataSize, Endian.little);
    ascii(8, 'WAVE');
    ascii(12, 'fmt ');
    bytes.setUint32(16, 16, Endian.little);
    bytes.setUint16(20, 1, Endian.little);
    bytes.setUint16(22, 1, Endian.little);
    bytes.setUint32(24, sampleRate, Endian.little);
    bytes.setUint32(28, sampleRate * 2, Endian.little);
    bytes.setUint16(32, 2, Endian.little);
    bytes.setUint16(34, 16, Endian.little);
    ascii(36, 'data');
    bytes.setUint32(40, dataSize, Endian.little);
    return bytes.buffer.asUint8List();
  }

  Future<void> _downloadModelFile(
    String url,
    File destination,
    WhisperModelSpec spec,
    void Function(MediaProgress progress)? onProgress, {
    Dio? dio,
    bool insecure = false,
    CancelToken? cancelToken,
  }) async {
    final client = dio ?? _dio;
    final temp = File('${destination.path}.part');
    final resumeFrom = temp.existsSync() ? await temp.length() : 0;
    final stopwatch = Stopwatch()..start();
    AppLogger.instance.info(
      'media-model',
      'Downloading model',
      data: {
        'tier': spec.tier,
        'url': url,
        'bytes': spec.bytes,
        'resumeFrom': resumeFrom,
        'insecureTls': insecure,
      },
    );
    await _downloadResumable(
      client,
      url,
      temp,
      'Whisper 模型',
      onProgress,
      cancelToken: cancelToken,
    );
    onProgress?.call(
      const MediaProgress(stage: 'model', message: '正在校验模型…', fraction: 1),
    );
    final length = await temp.length();
    if (length != spec.bytes) {
      await temp.delete();
      throw StateError('模型大小校验失败：$length / ${spec.bytes}');
    }
    final digest = await sha256.bind(temp.openRead()).first;
    if (digest.toString() != spec.sha256) {
      await temp.delete();
      throw StateError('模型 SHA-256 校验失败：$digest');
    }
    if (destination.existsSync()) await destination.delete();
    await temp.rename(destination.path);
    final seconds = stopwatch.elapsedMilliseconds / 1000;
    AppLogger.instance.info(
      'media-model',
      'Model ready',
      data: {
        'tier': spec.tier,
        'bytes': length,
        'seconds': seconds,
        'insecureTls': insecure,
      },
    );
  }

  bool _isCertificateError(Object? error) {
    if (error == null) return false;
    final text = error.toString();
    if (text.contains('CERTIFICATE_VERIFY_FAILED') ||
        text.contains('HandshakeException')) {
      return true;
    }
    if (error is DioException && error.error != null) {
      final inner = error.error!;
      return inner is HandshakeException ||
          inner is TlsException ||
          inner.toString().contains('CERTIFICATE_VERIFY_FAILED');
    }
    return false;
  }

  String _label(MediaTool tool) => switch (tool) {
    MediaTool.ffmpeg => 'FFmpeg',
    MediaTool.ytDlp => 'yt-dlp',
    MediaTool.whisper => 'whisper.cpp',
  };

  /// Detects hardware acceleration available to whisper/ffmpeg.
  /// Downloads the optional CUDA pack published next to the installer and
  /// activates it. The bundled CPU runtime stays in place, so turning hardware
  /// acceleration off (or a failed CUDA run) still works.
  Future<MediaToolInfo> installCudaPack({
    void Function(MediaProgress progress)? onProgress,
  }) async {
    if (!Platform.isWindows) {
      throw StateError('CUDA 加速包仅支持 Windows');
    }
    final gpu = await WhisperCuda.detectGpu();
    if (gpu == null) {
      throw StateError('未检测到 NVIDIA 显卡');
    }
    final zip = File(p.join(toolsDirectory.path, 'whisper_cuda.tmp.zip'));
    try {
      onProgress?.call(
        const MediaProgress(
          stage: 'cuda',
          message: '正在下载 CUDA 加速包…',
          fraction: 0.02,
        ),
      );
      try {
        await _download(
          WhisperCuda.downloadUrl,
          zip,
          onProgress,
          label: 'CUDA 加速包',
          allowMirror: true,
          validate: _looksLikeZip,
        );
      } catch (error) {
        await _logWhisper('current CUDA pack unavailable: $error');
        onProgress?.call(
          const MediaProgress(
            stage: 'cuda',
            message: '正在查找可沿用的 CUDA 加速包…',
            fraction: 0.02,
          ),
        );
        final releases = await _getJsonList(
          WhisperCuda.releasesApiUrl,
          allowMirror: true,
          logFailures: true,
        );
        if (releases == null) rethrow;
        final fallback = WhisperCuda.findPackDownloadUrl(releases);
        if (fallback == null) {
          throw StateError(
            '当前版本未发布 CUDA 加速包，也没有找到可沿用的历史版本；'
            '请从历史 Release 下载后用“从文件…”安装',
          );
        }
        if (fallback == WhisperCuda.downloadUrl) rethrow;
        await _logWhisper('using previous CUDA pack: $fallback');
        final part = File('${zip.path}.part');
        if (part.existsSync()) await part.delete();
        onProgress?.call(
          const MediaProgress(
            stage: 'cuda',
            message: '正在下载上一版 CUDA 加速包…',
            fraction: 0.02,
          ),
        );
        await _download(
          fallback,
          zip,
          onProgress,
          label: 'CUDA 加速包',
          allowMirror: true,
          validate: _looksLikeZip,
        );
      }
      await _installCudaArchive(zip, onProgress: onProgress);
      AppLogger.instance.info(
        'media-tools',
        'CUDA pack installed',
        data: {'gpu': gpu.name, 'driver': gpu.driverVersion},
      );
      return _tools[MediaTool.whisper]!;
    } finally {
      try {
        if (zip.existsSync()) await zip.delete();
      } catch (_) {}
    }
  }

  /// Installs a CUDA pack the user downloaded by other means (mirror, shared
  /// drive, manual GitHub download). The archive is validated before anything
  /// is replaced, so a wrong file never breaks a working CPU setup.
  Future<MediaToolInfo> installCudaPackFromFile(
    File archive, {
    void Function(MediaProgress progress)? onProgress,
  }) async {
    if (!Platform.isWindows) {
      throw StateError('CUDA 加速包仅支持 Windows');
    }
    if (!archive.existsSync()) {
      throw StateError('找不到 CUDA 加速包文件');
    }
    if (!await _looksLikeZip(archive)) {
      throw StateError('所选文件不是有效的 CUDA 加速包（ZIP）');
    }
    onProgress?.call(
      const MediaProgress(
        stage: 'cuda',
        message: '正在校验本地 CUDA 加速包…',
        fraction: 0.1,
      ),
    );
    await _installCudaArchive(archive, onProgress: onProgress);
    AppLogger.instance.info(
      'media-tools',
      'CUDA pack installed from local file',
      data: {'path': archive.path},
    );
    return _tools[MediaTool.whisper]!;
  }

  Future<void> _installCudaArchive(
    File zip, {
    void Function(MediaProgress progress)? onProgress,
  }) async {
    final staging = Directory(
      p.join(toolsDirectory.path, 'whisper_cuda_extract.tmp'),
    );
    try {
      if (await staging.exists()) await staging.delete(recursive: true);
      await staging.create(recursive: true);
      final archive = ZipDecoder().decodeBytes(await zip.readAsBytes());
      await _extractArchive(archive, staging);
      final binary =
          _findFile(staging, ['whisper-cli.exe']) ??
          _findFile(staging, ['whisper-cli']);
      if (binary == null) {
        throw StateError('CUDA 加速包缺少 whisper-cli');
      }
      final hasCudaRuntime = staging
          .listSync(recursive: true)
          .whereType<File>()
          .any((file) => p.basename(file.path).startsWith('cudart64_'));
      if (!hasCudaRuntime) {
        throw StateError('这不是 CUDA 加速包（缺少 cudart64 运行库）');
      }
      onProgress?.call(
        const MediaProgress(
          stage: 'cuda',
          message: '正在启用 CUDA 加速…',
          fraction: 0.9,
        ),
      );
      if (await cudaDirectory.exists()) {
        await cudaDirectory.delete(recursive: true);
      }
      await cudaDirectory.create(recursive: true);
      await for (final entity in binary.parent.list()) {
        if (entity is File) {
          await entity.copy(p.join(cudaDirectory.path, p.basename(entity.path)));
        }
      }
      if (!cudaInstalled) {
        throw StateError('CUDA 加速包解压后缺少 whisper-cli.exe');
      }
      _tools[MediaTool.whisper] = await _detect(MediaTool.whisper);
      onProgress?.call(
        const MediaProgress(
          stage: 'cuda',
          message: 'CUDA 加速包已安装',
          fraction: 1,
        ),
      );
    } finally {
      try {
        if (await staging.exists()) await staging.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// Deletes the CUDA pack and returns to the bundled CPU runtime.
  Future<MediaToolInfo> removeCudaPack() async {
    if (await cudaDirectory.exists()) {
      await cudaDirectory.delete(recursive: true);
    }
    _tools[MediaTool.whisper] = await _detect(MediaTool.whisper);
    return _tools[MediaTool.whisper]!;
  }

  String accelerationHint() {
    final platform = PlatformInfo.detect();
    if (platform.kind == PlatformKind.macos) return 'Metal / VideoToolbox';
    if (platform.kind == PlatformKind.windows) {
      return cudaInstalled && settings().mediaGpu
          ? 'CUDA（已启用）'
          : 'CPU（可下载 CUDA 加速包）';
    }
    if (platform.kind == PlatformKind.linux) return 'CUDA / VA-API（如可用）';
    return 'CPU';
  }
}
