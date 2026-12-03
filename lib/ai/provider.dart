// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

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
      return config.isConfigured;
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
