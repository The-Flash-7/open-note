// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;

import '../logger.dart';

/// A local, non-blocking encrypted secret vault.
///
/// Why not the platform keychain? An unsigned/ad-hoc macOS build triggers a
/// blocking Keychain authorization prompt on every launch, and some Windows
/// builds have no DPAPI keyring available. A local AES-GCM vault with a
/// 0600 key file is predictable, offline and never blocks startup. The tradeoff
/// is that an attacker who can read the app-support directory can also read
/// the key; this is documented in the security settings.
class SecretVault {
  SecretVault(this.rootDirectory);

  final Directory rootDirectory;
  static const _fileName = 'secrets.vault';
  static const _keyFileName = 'secrets.key';

  final AesGcm _algorithm = AesGcm.with256bits();
  late SecretKey _key;
  Map<String, Map<String, String>> _entries = {};
  bool _ready = false;

  File get _file => File(p.join(rootDirectory.path, _fileName));
  File get _keyFile => File(p.join(rootDirectory.path, _keyFileName));

  Future<void> init() async {
    if (_ready) return;
    await rootDirectory.create(recursive: true);
    _key = SecretKey(await _loadOrCreateKey());
    if (_file.existsSync()) {
      try {
        final raw = jsonDecode(await _file.readAsString());
        if (raw is Map) {
          _entries = raw.map(
            (key, value) => MapEntry(
              key.toString(),
              Map<String, String>.from(
                (value as Map).map(
                  (k, v) => MapEntry(k.toString(), v.toString()),
                ),
              ),
            ),
          );
        }
      } catch (error) {
        AppLogger.instance.warn(
          'secrets',
          'Failed to read vault',
          error: error,
        );
        _entries = {};
      }
    }
    _ready = true;
  }

  Future<Uint8List> _loadOrCreateKey() async {
    if (_keyFile.existsSync()) {
      final bytes = await _keyFile.readAsBytes();
      if (bytes.length == 32) return bytes;
    }
    final random = Random.secure();
    final bytes = Uint8List.fromList(
      List<int>.generate(32, (_) => random.nextInt(256)),
    );
    await _keyFile.writeAsBytes(bytes, flush: true);
    if (!Platform.isWindows) {
      try {
        await Process.run('chmod', ['600', _keyFile.path]);
      } catch (_) {}
    }
    return bytes;
  }

  Future<String?> read(String key) async {
    await init();
    final entry = _entries[key];
    if (entry == null) return null;
    try {
      final nonce = base64Decode(entry['n']!);
      final cipher = base64Decode(entry['c']!);
      final mac = Mac(base64Decode(entry['m']!));
      final box = SecretBox(cipher, nonce: nonce, mac: mac);
      final clear = await _algorithm.decrypt(box, secretKey: _key);
      return utf8.decode(clear);
    } catch (error) {
      AppLogger.instance.warn(
        'secrets',
        'Failed to decrypt $key',
        error: error,
      );
      return null;
    }
  }

  Future<void> write(String key, String value) async {
    await init();
    final nonce = _algorithm.newNonce();
    final box = await _algorithm.encrypt(
      utf8.encode(value),
      secretKey: _key,
      nonce: nonce,
    );
    _entries[key] = {
      'n': base64Encode(nonce),
      'c': base64Encode(box.cipherText),
      'm': base64Encode(box.mac.bytes),
    };
    await _flush();
  }

  Future<void> delete(String key) async {
    await init();
    _entries.remove(key);
    await _flush();
  }

  Future<void> _flush() async {
    await _file.writeAsString(jsonEncode(_entries), flush: true);
    if (!Platform.isWindows) {
      try {
        await Process.run('chmod', ['600', _file.path]);
      } catch (_) {}
    }
  }
}
