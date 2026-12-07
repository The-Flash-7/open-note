// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import '../core/cancellation.dart';
import '../domain/ai_provider.dart';
import 'models.dart';

abstract class AiProvider {
  AiProvider(this.config);

  final AiProviderConfig config;

  String get id => config.id;

  Stream<AiStreamEvent> stream(
    AiRequest request, {
    CancellationToken? cancellationToken,
  });

  Future<List<AiModelInfo>> fetchModels();

  Future<bool> testConnection() async {
    try {
      final models = await fetchModels();
      return models.isNotEmpty;
    } catch (_) {
      // A filled-in form is not a working connection: reporting success here
      // would hide a wrong key or URL behind a green toast, which is exactly
      // how the model picker ended up showing the built-in preset list.
      return false;
    }
  }
}

class AiProviderException implements Exception {
  AiProviderException(this.message, {this.statusCode, this.code});
  final String message;
  final int? statusCode;
  final String? code;

  @override
  String toString() => message;
}
