// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/domain/app_settings.dart';
import 'package:open_note/services/embedding_client.dart';
import 'package:open_note/services/python_gateway.dart';

class _FakeGateway extends PythonGateway {
  bool running = true;
  int embedCalls = 0;

  @override
  bool get isRunning => running;

  @override
  Future<List<List<double>>?> embed(List<String> texts) async {
    embedCalls++;
    return [for (final _ in texts) List<double>.filled(3, 0.1)];
  }
}

void main() {
  test(
    'warm-up only loads the local engine when local hybrid search uses it',
    () async {
      var settings = const AppSettings(embeddingMode: 'local');
      final gateway = _FakeGateway();
      final client = EmbeddingClient(
        gateway: gateway,
        settings: () => settings,
        provider: () => null,
      );

      gateway.running = false;
      expect(await client.warmUpLocal(), isFalse);
      expect(gateway.embedCalls, 0);

      gateway.running = true;
      expect(await client.warmUpLocal(), isTrue);
      expect(gateway.embedCalls, 1);

      settings = settings.copyWith(embeddingMode: 'remote');
      expect(await client.warmUpLocal(), isFalse);
      expect(gateway.embedCalls, 1);

      settings = settings.copyWith(embeddingMode: 'off');
      expect(await client.warmUpLocal(), isFalse);
      expect(gateway.embedCalls, 1);
    },
  );
}
