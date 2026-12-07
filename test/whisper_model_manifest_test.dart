// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/services/media/whisper_model_manifest.dart';

void main() {
  test('every selectable Whisper model has a size and SHA-256', () {
    expect(whisperModelSpecs.keys, ['tiny', 'base', 'small', 'medium']);
    for (final spec in whisperModelSpecs.values) {
      expect(spec.fileName, 'ggml-${spec.tier}.bin');
      expect(spec.bytes, greaterThan(0));
      expect(spec.sha256, hasLength(64));
      expect(RegExp(r'^[0-9a-f]{64}$').hasMatch(spec.sha256), isTrue);
    }
  });

  test('base model metadata matches the published LFS pointer', () {
    final base = whisperModelSpec('base');
    expect(base, isNotNull);
    expect(base!.bytes, 147951465);
    expect(
      base.sha256,
      '60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe',
    );
  });

  test('unknown tiers are rejected', () {
    expect(whisperModelSpec('large'), isNull);
  });
}
