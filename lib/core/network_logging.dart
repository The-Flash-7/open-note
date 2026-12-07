// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:dio/dio.dart';

import 'logger.dart';

/// Logs method, endpoint, status and latency without request headers or
/// bodies, so API keys and note contents never reach the diagnostics file.
Interceptor appNetworkLogger(String tag) {
  return InterceptorsWrapper(
    onRequest: (options, handler) {
      options.extra['opennote_started_us'] =
          DateTime.now().microsecondsSinceEpoch;
      AppLogger.instance.debug(
        tag,
        '→ ${options.method} ${_safeUri(options.uri)}',
      );
      handler.next(options);
    },
    onResponse: (response, handler) {
      final started = response.requestOptions.extra['opennote_started_us'];
      final elapsed = started is int
          ? ((DateTime.now().microsecondsSinceEpoch - started) / 1000)
                .toStringAsFixed(0)
          : '?';
      AppLogger.instance.debug(
        tag,
        '← ${response.statusCode} ${_safeUri(response.requestOptions.uri)} '
        '(${elapsed}ms)',
      );
      handler.next(response);
    },
    onError: (error, handler) {
      final started = error.requestOptions.extra['opennote_started_us'];
      final elapsed = started is int
          ? ((DateTime.now().microsecondsSinceEpoch - started) / 1000)
                .toStringAsFixed(0)
          : '?';
      AppLogger.instance.warn(
        tag,
        '✕ ${error.requestOptions.method} '
        '${_safeUri(error.requestOptions.uri)} '
        'status=${error.response?.statusCode ?? 'none'} (${elapsed}ms)',
        error: error.type == DioExceptionType.unknown ? error.error : null,
      );
      handler.next(error);
    },
  );
}

String _safeUri(Uri uri) {
  if (uri.query.isEmpty) return uri.toString();
  return uri.replace(query: '').toString();
}
