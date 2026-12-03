// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/logger.dart';
import '../core/platform_info.dart';
import '../domain/app_settings.dart';

/// Owns the optional local Python engine. The app must stay usable when the
/// engine is missing, so every call has a deterministic fallback.
class PythonGateway {
  PythonGateway();

  Process? _process;
  String? _baseUrl;
  String? _token;
  bool _starting = false;
  Future<bool>? _startFuture;

  bool get isRunning => _process != null && _baseUrl != null;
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
    _startFuture = _start(supportDirectory);
    final result = await _startFuture!;
    _startFuture = null;
    return result;
  }

  Future<bool> _start(Directory supportDirectory) async {
    if (_starting) return false;
    _starting = true;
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
      final modelDir = p.join(
        supportDirectory.path,
        'models',
        'embedding-gemma',
        'fp16',
      );
      if (Directory(modelDir).existsSync()) {
        args.addAll(['--model-dir', modelDir]);
      }

      final workingDirectory = executable.endsWith('.py')
          ? p.dirname(executable)
          : p.dirname(executable);

      _process = await Process.start(
        executable.endsWith('.py') ? _pythonExecutable() : executable,
        executable.endsWith('.py') ? [executable, ...args] : args,
        workingDirectory: workingDirectory,
        environment: {'OPENNOTE_ENGINE_TOKEN': token, 'PYTHONUNBUFFERED': '1'},
      );
      _process!.stdout.listen((data) {
        AppLogger.instance.debug('python', utf8.decode(data).trim());
      });
      _process!.stderr.listen((data) {
        AppLogger.instance.warn('python', utf8.decode(data).trim());
      });
      _process!.exitCode.then((code) {
        AppLogger.instance.warn('python', 'Engine exited with code $code');
        _process = null;
        _baseUrl = null;
      });

      _baseUrl = 'http://127.0.0.1:$port';
      _token = token;

      for (var i = 0; i < 50; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (await _healthy()) {
          AppLogger.instance.info('python', 'Engine ready at $_baseUrl');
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
    }
  }

  String? _findExecutable(Directory supportDirectory) {
    final candidates = <String>[
      p.join(supportDirectory.path, 'engine', 'opennote-engine'),
      p.join(supportDirectory.path, 'engine', 'opennote-engine.exe'),
      p.join(supportDirectory.path, 'engine', 'main.py'),
      p.join(Directory.current.path, 'engine', 'main.py'),
      p.join(Directory.current.path, 'embedding_service', 'main.py'),
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) return path;
    }
    return null;
  }

  String _pythonExecutable() {
    final home = Platform.environment['HOME'];
    final miniforge = home == null
        ? null
        : p.join(home, 'miniforge3', 'bin', 'python3');
    if (miniforge != null && File(miniforge).existsSync()) return miniforge;
    return 'python3';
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
    return base64UrlEncode(bytes);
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
    _process?.kill();
    _process = null;
    _baseUrl = null;
  }
}
