// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/domain/ai_provider.dart';

void main() {
  group('model metadata', () {
    test('parses the shape DeepSeek publishes from /models', () {
      final model = AiModelInfo.fromJson(const {
        'id': 'deepseek-flash',
        'object': 'model',
        'owned_by': 'deepseek',
        'name': 'DeepSeek-V4.1-Flash',
        'context_window': 1048576,
        'max_output_tokens': 393216,
        'input_modalities': ['text', 'image'],
        'output_modalities': ['text'],
        'effort': {
          'supported_levels': ['low', 'high', 'max'],
          'default_level': 'high',
        },
      });

      expect(model.id, 'deepseek-flash');
      expect(model.name, 'DeepSeek-V4.1-Flash');
      expect(model.contextWindow, 1048576);
      expect(model.maxOutputTokens, 393216);
      expect(model.supportsVision, isTrue);
      expect(model.supportsReasoning, isTrue);
      expect(model.label, 'DeepSeek-V4.1-Flash');
    });

    test('accepts the camelCase fields used by OpenAI-style gateways', () {
      final model = AiModelInfo.fromJson(const {
        'id': 'gpt-5.1',
        'contextWindow': 1000000,
        'maxOutputTokens': 128000,
        'supportsVision': true,
      });

      expect(model.contextWindow, 1000000);
      expect(model.maxOutputTokens, 128000);
      expect(model.supportsVision, isTrue);
      expect(model.supportsReasoning, isFalse);
    });

    test('keeps a display name separate from the id', () {
      final model = AiModelInfo.fromJson(const {
        'id': 'deepseek-v4-pro',
        'name': 'DeepSeek-V4-Pro',
      });
      expect(model.label, 'DeepSeek-V4-Pro');
      expect(model.id, 'deepseek-v4-pro');
    });
  });

  group('provider presets', () {
    test('DeepSeek preset matches the models the API lists', () {
      final preset = AiProviderPresets.deepSeek();
      expect(preset.baseUrl, 'https://api.deepseek.com');
      expect(preset.defaultModel, 'deepseek-flash');
      expect(preset.models.map((model) => model.id), [
        'deepseek-flash',
        'deepseek-v4-pro',
      ]);
      expect(preset.models.first.name, 'DeepSeek-V4.1-Flash');
      expect(preset.effectiveContextWindow, 1048576);
      expect(preset.models.first.maxOutputTokens, 393216);
    });

    test('binary windows read as 1M, not 1048.6k', () {
      expect(ModelContextWindows.label(1048576), '1M');
      expect(ModelContextWindows.label(1000000), '1M');
      expect(ModelContextWindows.label(1100000), '1.1M');
    });

    test('a pasted chat endpoint still derives working URLs', () {
      const config = AiProviderConfig(
        id: 'custom',
        name: 'Custom',
        protocol: AiProtocol.openaiCompatible,
        baseUrl: 'https://gateway.example.com/v1/chat/completions',
        defaultModel: 'model-a',
      );
      expect(
        config.chatCompletionsUrl,
        'https://gateway.example.com/v1/chat/completions',
      );
      expect(config.modelsUrls, ['https://gateway.example.com/v1/models']);
    });

    test('bare hosts try /v1/models before the documented /models', () {
      const config = AiProviderConfig(
        id: 'custom',
        name: 'Custom',
        protocol: AiProtocol.openaiCompatible,
        baseUrl: 'https://api.deepseek.com/',
        defaultModel: 'deepseek-flash',
      );
      expect(config.modelsUrls, [
        'https://api.deepseek.com/v1/models',
        'https://api.deepseek.com/models',
      ]);
    });

    test('Anthropic derives the messages endpoint', () {
      final preset = AiProviderPresets.anthropic();
      expect(
        preset.chatCompletionsUrl,
        'https://api.anthropic.com/v1/messages',
      );
      expect(preset.modelsUrls, ['https://api.anthropic.com/v1/models']);
    });
  });
}
