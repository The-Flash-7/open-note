// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../ai/ai_client.dart';
import '../core/security/secret_vault.dart';
import '../core/logger.dart';
import '../data/database/settings_dao.dart';
import '../domain/ai_provider.dart';
import '../domain/app_settings.dart';

/// Owns app settings, provider secrets and the currently active AI client.
/// Secrets never live in the settings JSON; they go to the OS keychain.
class SettingsStore extends ChangeNotifier {
  SettingsStore({required this.dao, required this.vault});

  static const _settingsKey = 'app.settings.v3';
  static const _apiKeyPrefix = 'apikey.';

  final SettingsDao dao;
  final SecretVault vault;

  AppSettings _settings = AppSettings.initial();
  bool _loaded = false;

  AppSettings get settings => _settings;
  bool get isLoaded => _loaded;

  Future<void> load() async {
    if (_loaded) return;
    try {
      final json = await dao.getJson(_settingsKey);
      if (json.isNotEmpty) {
        _settings = AppSettings.fromJson(json);
      } else {
        _settings = AppSettings.initial();
      }
      final providers = <AiProviderConfig>[];
      var migratedPlaintextKey = false;
      var migratedProviders = false;
      for (final provider in _settings.providers) {
        final migrated =
            AiProviderPresets.migrateStoredAnthropic(provider) ??
            AiProviderPresets.migrateStoredOpenAi(provider);
        final current = migrated ?? provider;
        if (migrated != null) migratedProviders = true;
        final key = await _readKey(current.id);
        if (key != null) {
          providers.add(current.copyWith(apiKey: key));
        } else {
          providers.add(current);
          if (current.apiKey.isNotEmpty) {
            await _writeKey(current.id, current.apiKey);
            migratedPlaintextKey = true;
          }
        }
      }
      _settings = _settings.copyWith(providers: providers);
      if (migratedPlaintextKey || migratedProviders) {
        await dao.putJson(_settingsKey, _sanitised(_settings));
      }
    } catch (error, stack) {
      AppLogger.instance.warn(
        'settings',
        'Failed to load settings',
        error: error,
        stackTrace: stack,
      );
      _settings = AppSettings.initial();
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> update(AppSettings value) async {
    _settings = value;
    await dao.putJson(_settingsKey, _sanitised(value));
    notifyListeners();
  }

  Future<void> patch(AppSettings Function(AppSettings current) mutate) =>
      update(mutate(_settings));

  Future<void> setActiveProvider(String id) async {
    await update(_settings.copyWith(activeProviderId: id));
  }

  Future<void> upsertProvider(AiProviderConfig provider) async {
    final providers = [..._settings.providers];
    final index = providers.indexWhere((p) => p.id == provider.id);
    if (index >= 0) {
      providers[index] = provider;
    } else {
      providers.add(provider);
    }
    if (provider.apiKey.isNotEmpty) {
      await _writeKey(provider.id, provider.apiKey);
    }
    await update(_settings.copyWith(providers: providers));
  }

  Future<void> removeProvider(String id) async {
    // The provider powering the current session cannot be deleted from under
    // it; the user has to switch to another provider first.
    if (_settings.activeProviderId == id) return;
    final providers = _settings.providers
        .where((provider) => provider.id != id)
        .toList();
    await _deleteKey(id);
    await update(
      _settings.copyWith(
        providers: providers,
        activeProviderId: _settings.activeProviderId == id
            ? null
            : _settings.activeProviderId,
      ),
    );
  }

  String? apiKeyFor(String providerId) {
    for (final provider in _settings.providers) {
      if (provider.id == providerId) {
        return provider.apiKey.isEmpty ? null : provider.apiKey;
      }
    }
    return null;
  }

  AiClient? client({bool fast = false}) {
    final provider = fast ? _settings.fastProvider : _settings.activeProvider;
    if (provider == null || !provider.isConfigured) return null;
    return AiClient(provider);
  }

  AiClient? clientFor(String providerId) {
    for (final provider in _settings.providers) {
      if (provider.id == providerId && provider.isConfigured) {
        return AiClient(provider);
      }
    }
    return null;
  }

  Map<String, Object?> _sanitised(AppSettings settings) {
    final json = settings.toJson();
    final providers = settings.providers
        .map((provider) => provider.toJson(includeApiKey: false))
        .toList();
    json['providers'] = providers;
    return json;
  }

  Future<String?> _readKey(String providerId) async {
    try {
      return await vault.read('$_apiKeyPrefix$providerId');
    } catch (error) {
      AppLogger.instance.warn(
        'settings',
        'Failed to read API key from vault',
        error: error,
      );
      return null;
    }
  }

  Future<void> _writeKey(String providerId, String value) async {
    try {
      await vault.write('$_apiKeyPrefix$providerId', value);
    } catch (error) {
      AppLogger.instance.warn(
        'settings',
        'Failed to persist API key',
        error: error,
      );
    }
  }

  Future<void> _deleteKey(String providerId) async {
    try {
      await vault.delete('$_apiKeyPrefix$providerId');
    } catch (_) {}
  }

  String exportForBackup() => jsonEncode(_sanitised(_settings));
}
