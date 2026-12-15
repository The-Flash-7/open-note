// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/logger.dart';
import '../core/platform_info.dart';
import '../domain/app_settings.dart';
import 'embedding_model_files.dart';
import 'engine_installer.dart';

/// Owns the optional local Python engine. The app must stay usable when the
/// engine is missing, so every call has a deterministic fallback.
///
/// This is a [ChangeNotifier] because the settings page shows the live engine
/// state. The first launch after installing the app can spend a while on the
/// Gatekeeper scan of the freshly extracted binary, so "starting" is a real
/// state users need to see instead of a permanent "not running".
class PythonGateway extends ChangeNotifier {
  PythonGateway();

  Process? _process;
  String? _baseUrl;
  String? _token;
  bool _starting = false;
  Future<bool>? _startFuture;

  bool get isRunning => _process != null && _baseUrl != null;
  bool get isStarting => _starting || _startFuture != null;
  String? get baseUrl => _baseUrl;
  String? get token => _token;

  Future<bool> ensureStarted({
    required Directory supportDirectory,
    AppSettings? settings,
  }) async {
    if (PlatformInfo.detect().isMobile || PlatformInfo.detect().isWeb) {
      return false;
    }
    if (await _healthy()) return true;
    if (_startFuture != null) return _startFuture!;
    _startFuture = _start(supportDirectory, settings);
    notifyListeners();
    final result = await _startFuture!;
    _startFuture = null;
    notifyListeners();
    return result;
  }

  Future<bool> _start(Directory supportDirectory, AppSettings? settings) async {
    if (_starting) return false;
    _starting = true;
    notifyListeners();
    try {
      final executable = _findExecutable(supportDirectory);
      if (executable == null) {
        AppLogger.instance.info('python', 'No local engine executable found');
        return false;
      }

      final port = await _freePort();
      final token = _randomToken();
      final dataDir = p.join(supportDirectory.path, 'engine_data');
      await Directory(dataDir).create(recursive: true);

      final args = <String>[
        '--port',
        '$port',
        '--host',
        '127.0.0.1',
        '--token',
        token,
        '--data-dir',
        dataDir,
        '--parent-pid',
        '$pid',
      ];
      final modelFiles = EmbeddingModelFiles(supportDirectory);
      final requested = modelFiles.byId(settings?.localEmbeddingVariant);
      final variant = (requested != null && modelFiles.isCompleteFor(requested))
          ? requested
          : modelFiles.installedVariant;
      if (variant != null) {
        args.addAll(['--model-dir', modelFiles.variantDirectory(variant).path]);
      }

      final workingDirectory = executable.endsWith('.py')
          ? p.dirname(executable)
          : p.dirname(executable);

      File? engineLog;
      try {
        engineLog = File(p.join(supportDirectory.path, 'engine.log'));
        await engineLog.writeAsString(
          '${DateTime.now().toIso8601String()} starting $executable\n',
        );
      } catch (_) {
        engineLog = null;
      }
      void appendLog(String source, String line) {
        try {
          engineLog?.writeAsStringSync(
            '${DateTime.now().toIso8601String()} [$source] $line\n',
            mode: FileMode.append,
          );
        } catch (_) {}
      }

      _process = await Process.start(
        executable.endsWith('.py') ? _pythonExecutable() : executable,
        executable.endsWith('.py') ? [executable, ...args] : args,
        workingDirectory: workingDirectory,
        environment: {'OPENNOTE_ENGINE_TOKEN': token, 'PYTHONUNBUFFERED': '1'},
      );
      _process!.stdout.listen((data) {
        final text = utf8.decode(data).trim();
        AppLogger.instance.debug('python', text);
        appendLog('stdout', text);
      });
      _process!.stderr.listen((data) {
        final text = utf8.decode(data).trim();
        AppLogger.instance.warn('python', text);
        appendLog('stderr', text);
      });
      _process!.exitCode.then((code) {
        AppLogger.instance.warn('python', 'Engine exited with code $code');
        appendLog('exit', 'engine exited with code $code');
        _process = null;
        _baseUrl = null;
        notifyListeners();
      });

      _baseUrl = 'http://127.0.0.1:$port';
      _token = token;

      // The first launch after install can be much slower than later ones:
      // macOS scans the freshly extracted 60 MB binary, and a cold ONNX load
      // adds a few more seconds. Timing out after 10s killed an engine that
      // was still starting and left the settings page stuck on "not running"
      // forever. Wait long enough for a cold start, and keep checking whether
      // the process died instead of only counting iterations.
      const attempts = 300; // 300 x 200 ms = 60 s
      for (var i = 0; i < attempts; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (await _healthy()) {
          AppLogger.instance.info('python', 'Engine ready at $_baseUrl');
          notifyListeners();
          return true;
        }
        if (_process == null) return false;
      }
      AppLogger.instance.warn('python', 'Engine did not become healthy');
      await stop();
      return false;
    } catch (error, stack) {
      AppLogger.instance.error(
        'python',
        'Failed to start engine',
        error: error,
        stackTrace: stack,
      );
      return false;
    } finally {
      _starting = false;
      notifyListeners();
    }
  }

  String? _findExecutable(Directory supportDirectory) {
    final current = EngineInstaller.currentBinary(supportDirectory);
    final candidates = <String>[
      if (current.existsSync()) current.path,
      if (Platform.isWindows)
        p.join(supportDirectory.path, 'engine', 'opennote-engine.exe'),
      if (!Platform.isWindows)
        p.join(supportDirectory.path, 'engine', 'opennote-engine'),
      p.join(supportDirectory.path, 'engine', 'opennote-engine'),
      p.join(supportDirectory.path, 'engine', 'opennote-engine.exe'),
      p.join(supportDirectory.path, 'engine', 'main.py'),
      p.join(Directory.current.path, 'engine', 'main.py'),
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) return path;
    }
    return null;
  }

  /// Interpreter used only for the source fallback (`engine/main.py`).
  ///
  /// Packaged builds use the bundled `opennote-engine[.exe]` and never reach
  /// this method. An explicit `OPENNOTE_PYTHON` is for developers who want a
  /// specific environment; otherwise use the interpreter already on PATH.
  /// Do not guess Miniforge/Anaconda layout here: those paths are specific to
  /// one build machine and do not exist on other users' computers.
  String _pythonExecutable() {
    final override = Platform.environment['OPENNOTE_PYTHON']?.trim();
    if (override != null && override.isNotEmpty) return override;
    return Platform.isWindows ? 'python' : 'python3';
  }

  Future<int> _freePort() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  }

  String _randomToken() {
    final random = math.Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    // base64url can start with '-', which argparse reads as the next option and
    // rejects with "argument --token: expected one argument". Hex is always
    // safe and still 256 bits of entropy.
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<bool> _healthy() async {
    if (_baseUrl == null) return false;
    try {
      final response = await http
          .get(Uri.parse('$_baseUrl/health'))
          .timeout(const Duration(seconds: 2));
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    if (_token != null) 'Authorization': 'Bearer $_token',
  };

  Future<Map<String, dynamic>?> post(
    String path,
    Map<String, Object?> body, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    if (_baseUrl == null) return null;
    try {
      final response = await http
          .post(
            Uri.parse('$_baseUrl$path'),
            headers: _headers,
            body: jsonEncode(body),
          )
          .timeout(timeout);
      if (response.statusCode >= 400) {
        AppLogger.instance.warn(
          'python',
          'POST $path failed: ${response.statusCode} ${response.body}',
        );
        return null;
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      return decoded is Map
          ? decoded.map((k, v) => MapEntry(k.toString(), v))
          : null;
    } catch (error) {
      AppLogger.instance.warn('python', 'POST $path failed', error: error);
      return null;
    }
  }

  /// Extracts text from a document through the bundled engine.
  ///
  /// [path] must live under the engine data directory; the engine rejects
  /// paths outside it so a compromised token cannot read arbitrary files.
  Future<String?> parseDocument(
    String path, {
    Duration timeout = const Duration(seconds: 180),
  }) async {
    if (!isRunning) return null;
    final result = await post('/v1/parse', {'path': path}, timeout: timeout);
    final text = result?['text'];
    return text is String ? text : null;
  }

  Future<List<List<double>>?> embed(List<String> texts) async {
    if (!isRunning) return null;
    final result = await post('/v1/embed', {
      'texts': texts,
      'model': 'embeddinggemma-300m',
    });
    if (result == null) return null;
    final embeddings = result['embeddings'];
    if (embeddings is! List) return null;
    try {
      return embeddings
          .map(
            (row) => (row as List).map((v) => (v as num).toDouble()).toList(),
          )
          .toList();
    } catch (_) {
      return null;
    }
  }

  Future<void> stop() async {
    final process = _process;
    final wasRunning = process != null || _baseUrl != null;
    _process = null;
    _baseUrl = null;
    process?.kill();
    // Give the PyInstaller bootloader (and its Python child) time to release
    // the ONNX files. On Windows a loaded model file stays locked otherwise,
    // which breaks switching variants. The child also exits by itself when its
    // parent pid disappears, so this is bounded by the timeout.
    try {
      await process?.exitCode.timeout(const Duration(seconds: 5));
    } catch (_) {}
    if (wasRunning) notifyListeners();
  }

  /// Restarts the engine so a newly installed model directory is picked up.
  ///
  /// `--model-dir` is fixed at process start; without a restart the engine
  /// would keep serving `/v1/embed` with `503 model directory not configured`.
  Future<bool> restart({
    required Directory supportDirectory,
    AppSettings? settings,
  }) async {
    await stop();
    return ensureStarted(
      supportDirectory: supportDirectory,
      settings: settings,
    );
  }
}
