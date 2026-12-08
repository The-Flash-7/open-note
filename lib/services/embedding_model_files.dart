// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:path/path.dart' as p;

/// One file of an embedding model variant, with the byte count the downloader
/// verifies after transfer.
class ModelFileSpec {
  const ModelFileSpec({
    required this.remotePath,
    required this.localRelativePath,
    required this.bytes,
    this.sha256,
  });

  /// Path inside the Hugging Face repository.
  final String remotePath;

  /// Path relative to the `embedding-gemma` model directory.
  final String localRelativePath;

  final int bytes;

  /// Expected SHA-256 from the pinned Hugging Face LFS pointer.
  ///
  /// Optional only for synthetic test fixtures; production variants always
  /// set it so a mirror cannot substitute a different file of the same size.
  final String? sha256;
}

/// A downloadable ONNX variant of the same EmbeddingGemma model.
class EmbeddingModelVariant {
  const EmbeddingModelVariant({
    required this.id,
    required this.label,
    required this.description,
    required this.files,
  });

  final String id;
  final String label;
  final String description;
  final List<ModelFileSpec> files;

  int get bytes => files.fold<int>(0, (sum, file) => sum + file.bytes);
}

abstract final class EmbeddingModelVariants {
  static const fp16 = EmbeddingModelVariant(
    id: 'fp16',
    label: '高精度 FP16',
    description: '质量最好，体积最大',
    files: [
      ModelFileSpec(
        remotePath: 'onnx/model_fp16.onnx',
        localRelativePath: 'fp16/model_fp16.onnx',
        bytes: 655263,
        sha256:
            'dcfaf21ff7cae91af9295366ac0d7352efcadeaf7deefb98f82d5056502d0bf2',
      ),
      ModelFileSpec(
        remotePath: 'onnx/model_fp16.onnx_data',
        localRelativePath: 'fp16/model_fp16.onnx_data',
        bytes: 617434112,
        sha256:
            '1cd839755aa8e24d5af7f16ef275b12d717a4401bb009099b8c17e4156d3d5d5',
      ),
      ModelFileSpec(
        remotePath: 'tokenizer.json',
        localRelativePath: 'tokenizer.json',
        bytes: 20323312,
        sha256:
            '4dda02faaf32bc91031dc8c88457ac272b00c1016cc679757d1c441b248b9c47',
      ),
    ],
  );

  static const quantized = EmbeddingModelVariant(
    id: 'quantized',
    label: '均衡 INT8',
    description: '质量与体积折中',
    files: [
      ModelFileSpec(
        remotePath: 'onnx/model_quantized.onnx',
        localRelativePath: 'quantized/model_quantized.onnx',
        bytes: 567874,
        sha256:
            '172efde319fe1542dc41f31be6154910b05b78f7a861c265c4600eec906bd6d8',
      ),
      ModelFileSpec(
        remotePath: 'onnx/model_quantized.onnx_data',
        localRelativePath: 'quantized/model_quantized.onnx_data',
        bytes: 308890624,
        sha256:
            '705626e28e4c23c82ade34566b4197d97f534c12275fa406dfb71e9937d388c0',
      ),
      ModelFileSpec(
        remotePath: 'tokenizer.json',
        localRelativePath: 'tokenizer.json',
        bytes: 20323312,
        sha256:
            '4dda02faaf32bc91031dc8c88457ac272b00c1016cc679757d1c441b248b9c47',
      ),
    ],
  );

  static const q4 = EmbeddingModelVariant(
    id: 'q4',
    label: '轻量 Q4',
    description: '体积最小，适合低配设备和快速下载',
    files: [
      ModelFileSpec(
        remotePath: 'onnx/model_q4.onnx',
        localRelativePath: 'q4/model_q4.onnx',
        bytes: 519322,
        sha256:
            'ad1dfee81a70f7944b9b9d1cc6e48075b832881cf33fab2f2b248be78f3f0043',
      ),
      ModelFileSpec(
        remotePath: 'onnx/model_q4.onnx_data',
        localRelativePath: 'q4/model_q4.onnx_data',
        bytes: 196725760,
        sha256:
            '599962c3143b040de2dd05e5975be3e9091dd067cacc6a8f7186e3203bab9e02',
      ),
      ModelFileSpec(
        remotePath: 'tokenizer.json',
        localRelativePath: 'tokenizer.json',
        bytes: 20323312,
        sha256:
            '4dda02faaf32bc91031dc8c88457ac272b00c1016cc679757d1c441b248b9c47',
      ),
    ],
  );

  /// Engine precedence order. The engine's `MODEL_FILES` checks fp16 first, so
  /// `installedVariant` uses the same order when several directories exist.
  static const List<EmbeddingModelVariant> all = [fp16, quantized, q4];

  static const EmbeddingModelVariant recommended = q4;

  static EmbeddingModelVariant? byId(String? id) {
    if (id == null) return null;
    for (final variant in all) {
      if (variant.id == id) return variant;
    }
    return null;
  }
}

/// Paths and validation for the downloadable EmbeddingGemma variants.
///
/// Every variant lives in its own directory (`fp16/`, `quantized/`, `q4/`) so
/// switching models never has to delete files the running engine still has
/// open. The tokenizer is shared one level above.
class EmbeddingModelFiles {
  EmbeddingModelFiles(
    this.rootDirectory, {
    List<EmbeddingModelVariant>? variants,
  }) : variants = variants ?? EmbeddingModelVariants.all;

  final Directory rootDirectory;
  final List<EmbeddingModelVariant> variants;

  static const String repo = 'onnx-community/embeddinggemma-300m-ONNX';

  /// Pin the revision so the byte counts above cannot drift under us.
  static const String revision = '5090578d9565bb06545b4552f76e6bc2c93e4a66';

  static const String modelDirectoryName = 'embedding-gemma';

  Directory get modelDirectory =>
      Directory(p.join(rootDirectory.path, 'models', modelDirectoryName));

  Directory variantDirectory(EmbeddingModelVariant variant) =>
      Directory(p.join(modelDirectory.path, variant.id));

  File fileFor(ModelFileSpec spec) => File(
    p.joinAll([modelDirectory.path, ...spec.localRelativePath.split('/')]),
  );

  EmbeddingModelVariant? byId(String? id) {
    if (id == null) return null;
    for (final variant in variants) {
      if (variant.id == id) return variant;
    }
    return null;
  }

  /// A file only counts when it has the exact size from the pinned revision.
  bool isCompleteFor(EmbeddingModelVariant variant) {
    try {
      for (final spec in variant.files) {
        final file = fileFor(spec);
        if (!file.existsSync() || file.lengthSync() != spec.bytes) {
          return false;
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  EmbeddingModelVariant? get installedVariant {
    for (final variant in variants) {
      if (isCompleteFor(variant)) return variant;
    }
    return null;
  }

  bool get isComplete => installedVariant != null;
}
