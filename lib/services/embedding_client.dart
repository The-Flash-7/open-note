// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' as crypto;
import 'package:http/http.dart' as http;

import '../core/text_tools.dart';
import '../domain/ai_provider.dart';
import '../domain/app_settings.dart';
import 'python_gateway.dart';

/// Embedding facade: local engine → configured remote endpoint → deterministic
/// hashed lexical embedding. The last fallback keeps retrieval useful even
/// when no model is installed.
class EmbeddingClient {
  EmbeddingClient({
    required this.gateway,
    required this.settings,
    required this.provider,
  });

  final PythonGateway gateway;
  final AppSettings Function() settings;
  final AiProviderConfig? Function() provider;

  final LinkedHashMap<String, List<double>> _queryCache = LinkedHashMap();
  static const int dimensions = 384;

  String get modelName {
    final current = settings();
    if (current.embeddingMode == 'local') return 'embeddinggemma-300m';
    return current.embeddingModel ??
        provider()?.embeddingModel ??
        'text-embedding-3-small';
  }

  bool get localAvailable => gateway.isRunning;

  bool get remoteAvailable {
    final config = provider();
    return config != null &&
        config.apiKey.isNotEmpty &&
        settings().embeddingMode == 'remote';
  }

  Future<List<double>?> embedOne(String text) async {
    final cached = _queryCache[text];
    if (cached != null) return cached;
    final values = await embed([text]);
    final value = (values != null && values.isNotEmpty) ? values.first : null;
    if (value != null) {
      _queryCache[text] = value;
      while (_queryCache.length > 256) {
        _queryCache.remove(_queryCache.keys.first);
      }
    }
    return value;
  }

  Future<List<List<double>>?> embed(List<String> texts) async {
    if (texts.isEmpty) return [];
    final mode = settings().embeddingMode;
    if (mode == 'off') return null;

    if (mode == 'local') {
      if (!gateway.isRunning) return null;
      final result = await gateway.embed(texts);
      if (result != null && result.length == texts.length) return result;
      return null;
    }

    final config = provider();
    if (config == null || config.apiKey.isEmpty) return null;
    final result = await _remoteEmbed(texts, config);
    if (result != null) return result;
    return null;
  }

  /// Loads the local embedding model before the first note query. The warm-up
  /// vector is discarded and is not added to the query cache.
  Future<bool> warmUpLocal() async {
    if (settings().embeddingMode != 'local' || !gateway.isRunning) return false;
    try {
      final vectors = await embed(const ['OpenNote embedding warm-up']);
      return vectors != null && vectors.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<List<List<double>>?> _remoteEmbed(
    List<String> texts,
    AiProviderConfig config,
  ) async {
    var base = config.baseUrl;
    if (base.endsWith('/')) base = base.substring(0, base.length - 1);
    final url = base.endsWith('/v1')
        ? '$base/embeddings'
        : '$base/v1/embeddings';
    try {
      final response = await http
          .post(
            Uri.parse(url),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${config.apiKey}',
              ...config.headers,
            },
            body: jsonEncode({'model': modelName, 'input': texts}),
          )
          .timeout(const Duration(seconds: 60));
      if (response.statusCode >= 400) return null;
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      final data = (json is Map && json['data'] is List)
          ? json['data'] as List
          : const [];
      final vectors = <List<double>>[];
      for (final item in data) {
        final embedding = (item is Map) ? item['embedding'] : null;
        if (embedding is List) {
          vectors.add(embedding.map((v) => (v as num).toDouble()).toList());
        }
      }
      return vectors.length == texts.length ? vectors : null;
    } catch (_) {
      return null;
    }
  }

  /// Deterministic fallback: hashed bag of words/bigrams, L2-normalised.
  List<double> hashEmbedding(String text) {
    final vector = List<double>.filled(dimensions, 0);
    final tokens = TextTools.searchTerms(text);
    if (tokens.isEmpty) {
      final hash = crypto.sha256.convert(utf8.encode(text)).bytes;
      for (var i = 0; i < hash.length; i++) {
        vector[i % dimensions] += (hash[i] - 128) / 128;
      }
    } else {
      for (final token in tokens) {
        final digest = crypto.sha256.convert(utf8.encode(token)).bytes;
        final index = ((digest[0] << 8) | digest[1]) % dimensions;
        final sign = (digest[2] & 1) == 0 ? 1.0 : -1.0;
        vector[index] += sign;
        final index2 = ((digest[3] << 8) | digest[4]) % dimensions;
        vector[index2] += sign * 0.5;
      }
    }
    final norm = _norm(vector);
    if (norm == 0) return vector;
    for (var i = 0; i < vector.length; i++) {
      vector[i] = vector[i] / norm;
    }
    return vector;
  }

  double _norm(List<double> values) {
    var sum = 0.0;
    for (final value in values) {
      sum += value * value;
    }
    return math.sqrt(sum);
  }
}
