// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../core/logger.dart';
import '../core/network_logging.dart';
import 'embedding_model_files.dart';

enum LocalEmbeddingModelState { absent, downloading, ready, error }

class LocalEmbeddingModelException implements Exception {
  const LocalEmbeddingModelException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Downloads, selects and validates the ONNX embedding model on demand.
///
/// The engine binary ships with onnxruntime/tokenizers but not with the model
/// files. Users can pick a precision/size variant; switching variants requires
/// restarting the engine (and rebuilding the stored vectors, handled by the
/// settings screen).
class LocalEmbeddingModel extends ChangeNotifier {
  LocalEmbeddingModel(
    this.rootDirectory, {
    Dio? dio,
    EmbeddingModelFiles? files,
    List<String>? mirrors,
    String? preferredVariantId,
    void Function(String variantId)? onVariantSelected,
  }) : files = files ?? EmbeddingModelFiles(rootDirectory),
       _mirrors =
           mirrors ??
           const [
             // Fast domestic proxy that supports the pinned HF revision.
             'https://aifasthub.com',
             // Large domestic host; this copy only exposes the mutable master
             // branch, so every file is verified by SHA-256 below.
             'https://www.modelscope.cn',
             // Existing mirror; supports the pinned revision.
             'https://hf-mirror.com',
             // Canonical source.
             'https://huggingface.co',
           ],
       _onVariantSelected = onVariantSelected,
       _dio =
           dio ??
           (Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 20),
               receiveTimeout: const Duration(minutes: 2),
             ),
           )..interceptors.add(appNetworkLogger('embedding-model'))) {
    final installed = this.files.installedVariant;
    _selectedVariant =
        this.files.byId(preferredVariantId) ??
        installed ??
        _defaultVariant(this.files);
    _state = this.files.isCompleteFor(_selectedVariant)
        ? LocalEmbeddingModelState.ready
        : LocalEmbeddingModelState.absent;
    if (_state == LocalEmbeddingModelState.ready) {
      _progress = 1;
      _received = _selectedVariant.bytes;
    }
  }

  final Directory rootDirectory;
  final EmbeddingModelFiles files;
  final List<String> _mirrors;
  final void Function(String variantId)? _onVariantSelected;
  final Dio _dio;

  late EmbeddingModelVariant _selectedVariant;
  LocalEmbeddingModelState _state = LocalEmbeddingModelState.absent;
  double _progress = 0;
  int _received = 0;
  int _completedBytes = 0;
  int _lastPercent = -1;
  String? _error;
  CancelToken? _cancel;
  bool _disposed = false;

  List<EmbeddingModelVariant> get variants => files.variants;
  EmbeddingModelVariant get selectedVariant => _selectedVariant;
  EmbeddingModelVariant? get installedVariant => files.installedVariant;
  LocalEmbeddingModelState get state => _state;
  double get progress => _progress;
  int get receivedBytes => _received;
  int get totalBytes => _selectedVariant.bytes;
  String? get error => _error;

  /// Whether the currently selected variant is fully installed.
  bool get installed => files.isCompleteFor(_selectedVariant);

  /// Whether any variant is installed (the engine can use it).
  bool get hasAnyInstalled => files.installedVariant != null;

  static EmbeddingModelVariant _defaultVariant(EmbeddingModelFiles files) {
    for (final variant in files.variants) {
      if (variant.id == EmbeddingModelVariants.recommended.id) return variant;
    }
    return files.variants.first;
  }

  void selectVariant(EmbeddingModelVariant variant) {
    if (_state == LocalEmbeddingModelState.downloading) return;
    if (_selectedVariant.id == variant.id) return;
    _selectedVariant = variant;
    _error = null;
    _completedBytes = 0;
    _lastPercent = -1;
    _progress = installed ? 1 : 0;
    _received = installed ? variant.bytes : 0;
    _state = installed
        ? LocalEmbeddingModelState.ready
        : LocalEmbeddingModelState.absent;
    _onVariantSelected?.call(variant.id);
    _notify();
  }

  /// Drops a pending (not downloaded) choice and goes back to the variant that
  /// is actually installed, so leaving settings cannot leave a misleading
  /// highlight on a version that is not in effect.
  void resetSelectionIfNotInstalled() {
    if (_state == LocalEmbeddingModelState.downloading ||
        _state == LocalEmbeddingModelState.error ||
        installed) {
      return;
    }
    final active = files.installedVariant;
    if (active == null) return;
    _selectedVariant = active;
    _state = LocalEmbeddingModelState.ready;
    _error = null;
    _progress = 1;
    _received = active.bytes;
    _completedBytes = 0;
    _lastPercent = -1;
    _onVariantSelected?.call(active.id);
    _notify();
  }

  Future<bool> download() async {
    if (_state == LocalEmbeddingModelState.downloading) return false;
    final variant = _selectedVariant;
    _state = LocalEmbeddingModelState.downloading;
    _error = null;
    _progress = 0;
    _received = 0;
    _completedBytes = 0;
    _lastPercent = -1;
    _notify();

    final cancel = _cancel = CancelToken();
    try {
      await files.modelDirectory.create(recursive: true);
      // Another variant may already have downloaded the shared tokenizer, and a
      // previous attempt may have finished some files. Keep those.
      for (final spec in variant.files) {
        final target = files.fileFor(spec);
        if (target.existsSync() && target.lengthSync() == spec.bytes) {
          _completedBytes += spec.bytes;
        }
      }
      _received = _completedBytes;
      _report(force: true);

      for (final spec in variant.files) {
        final target = files.fileFor(spec);
        if (target.existsSync() && target.lengthSync() == spec.bytes) continue;
        await _downloadOne(spec, target, cancel);
        _completedBytes += spec.bytes;
        _received = _completedBytes;
        _report(force: true);
      }

      if (!files.isCompleteFor(variant)) {
        throw const LocalEmbeddingModelException('下载的模型文件不完整，请重试。');
      }
      _state = LocalEmbeddingModelState.ready;
      _progress = 1;
      _received = variant.bytes;
      _lastPercent = 100;
      _notify();
      return true;
    } catch (error, stack) {
      if (error is DioException && CancelToken.isCancel(error)) {
        _state = installed
            ? LocalEmbeddingModelState.ready
            : LocalEmbeddingModelState.absent;
        _error = null;
        _progress = installed ? 1 : 0;
        _received = _completedBytes;
      } else {
        _state = LocalEmbeddingModelState.error;
        _error = error is LocalEmbeddingModelException
            ? error.message
            : '下载嵌入模型失败，请检查网络或代理设置后重试。';
        _progress = 0;
        _received = _completedBytes;
        AppLogger.instance.warn(
          'embedding-model',
          'Model download failed',
          error: error,
          stackTrace: stack,
        );
      }
      _notify();
      return false;
    } finally {
      _cancel = null;
      _notify();
    }
  }

  void cancel() {
    _cancel?.cancel('cancelled by user');
  }

  /// Removes the directories of the variants that are no longer selected.
  ///
  /// Call this after the engine has stopped: Windows keeps a lock on a loaded
  /// ONNX file, and deleting it under a running engine would fail.
  Future<void> removeOtherVariants({
    required EmbeddingModelVariant keep,
  }) async {
    for (final variant in files.variants) {
      if (variant.id == keep.id) continue;
      for (final spec in variant.files) {
        // The tokenizer is shared, never delete it with a variant.
        if (spec.localRelativePath == 'tokenizer.json') continue;
        final target = files.fileFor(spec);
        for (final file in [target, File('${target.path}.part')]) {
          try {
            if (await file.exists()) await file.delete();
          } catch (error) {
            AppLogger.instance.warn(
              'embedding-model',
              'Could not delete ${file.path}',
              error: error,
            );
          }
        }
      }
    }
    _notify();
  }

  Future<void> delete() async {
    if (_state == LocalEmbeddingModelState.downloading) {
      cancel();
      return;
    }
    for (final variant in files.variants) {
      for (final spec in variant.files) {
        final target = files.fileFor(spec);
        for (final file in [target, File('${target.path}.part')]) {
          try {
            if (await file.exists()) await file.delete();
          } catch (error) {
            AppLogger.instance.warn(
              'embedding-model',
              'Could not delete ${file.path}',
              error: error,
            );
          }
        }
      }
    }
    _state = LocalEmbeddingModelState.absent;
    _error = null;
    _progress = 0;
    _received = 0;
    _completedBytes = 0;
    _lastPercent = -1;
    _notify();
  }

  Future<void> _downloadOne(
    ModelFileSpec spec,
    File target,
    CancelToken cancel,
  ) async {
    final temp = File('${target.path}.part');
    for (final base in _mirrors) {
      if (cancel.isCancelled) {
        throw const LocalEmbeddingModelException('下载已取消');
      }
      final url = _downloadUrl(base, spec.remotePath);
      try {
        await target.parent.create(recursive: true);
        if (await temp.exists()) await temp.delete();
        AppLogger.instance.info(
          'embedding-model',
          'Downloading ${spec.localRelativePath}',
          data: {'url': url, 'bytes': spec.bytes},
        );
        final response = await _dio.download(
          url,
          temp.path,
          cancelToken: cancel,
          onReceiveProgress: (received, total) {
            final fileTotal = total > 0 ? total : spec.bytes;
            _received =
                _completedBytes + (received > fileTotal ? fileTotal : received);
            _report();
          },
        );
        final status = response.statusCode ?? 0;
        if (status < 200 || status >= 300) continue;
        if (!await temp.exists() || await temp.length() != spec.bytes) {
          try {
            await temp.delete();
          } catch (_) {}
          continue;
        }
        final expected = spec.sha256;
        if (expected != null) {
          final actual = await _sha256File(temp);
          if (actual != expected) {
            AppLogger.instance.warn(
              'embedding-model',
              'Checksum mismatch for ${spec.localRelativePath}',
              data: {'url': url, 'expected': expected, 'actual': actual},
            );
            try {
              await temp.delete();
            } catch (_) {}
            continue;
          }
          AppLogger.instance.info(
            'embedding-model',
            'Checksum verified for ${spec.localRelativePath}',
          );
        }
        if (await target.exists()) await target.delete();
        await temp.rename(target.path);
        AppLogger.instance.info(
          'embedding-model',
          'Ready ${spec.localRelativePath}',
          data: {'bytes': spec.bytes},
        );
        return;
      } catch (error, stack) {
        if (error is DioException && CancelToken.isCancel(error)) rethrow;
        AppLogger.instance.warn(
          'embedding-model',
          'Download attempt failed',
          error: error,
          stackTrace: stack,
          data: {'url': url},
        );
        try {
          if (await temp.exists()) await temp.delete();
        } catch (_) {}
      }
    }
    throw const LocalEmbeddingModelException('无法下载嵌入模型，请检查网络或代理设置后重试。');
  }

  String _downloadUrl(String base, String remotePath) {
    // ModelScope only exposes the mutable master branch for this repository;
    // the file SHA-256 check is what keeps that mirror honest.
    if (base.contains('modelscope.cn')) {
      return '$base/models/${EmbeddingModelFiles.repo}/resolve/master/$remotePath';
    }
    return '$base/${EmbeddingModelFiles.repo}/resolve/'
        '${EmbeddingModelFiles.revision}/$remotePath';
  }

  Future<String> _sha256File(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  void _report({bool force = false}) {
    final total = _selectedVariant.bytes;
    _progress = total <= 0 ? 0 : (_received / total).clamp(0.0, 1.0).toDouble();
    final percent = (_progress * 100).floor();
    if (!force && percent == _lastPercent) return;
    _lastPercent = percent;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancel?.cancel('model service disposed');
    super.dispose();
  }
}
