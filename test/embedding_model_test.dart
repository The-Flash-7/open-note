// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/services/embedding_model_files.dart';
import 'package:open_note/services/local_embedding_model.dart';

void main() {
  test('the three variants have the pinned sizes', () {
    expect(EmbeddingModelVariants.fp16.bytes, 638412687);
    expect(EmbeddingModelVariants.quantized.bytes, 329781810);
    expect(EmbeddingModelVariants.q4.bytes, 217568394);
  });

  test('every production embedding file has a pinned SHA-256', () {
    for (final variant in EmbeddingModelVariants.all) {
      for (final file in variant.files) {
        expect(file.sha256, hasLength(64), reason: file.localRelativePath);
        expect(
          RegExp(r'^[0-9a-f]{64}$').hasMatch(file.sha256!),
          isTrue,
          reason: file.localRelativePath,
        );
      }
    }
  });

  test('an empty data directory is not treated as an installed model', () {
    final temp = Directory.systemTemp.createTempSync('opennote-model-empty');
    addTearDown(() {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });
    expect(EmbeddingModelFiles(temp).isComplete, isFalse);
    expect(EmbeddingModelFiles(temp).installedVariant, isNull);
  });

  group('download and switch', () {
    late Directory temp;
    late HttpServer server;
    late List<int> bytesA;
    late List<int> bytesB;
    late EmbeddingModelVariant variantA;
    late EmbeddingModelVariant variantB;

    EmbeddingModelVariant variant(String id, String file, List<int> body) =>
        EmbeddingModelVariant(
          id: id,
          label: id,
          description: '',
          files: [
            ModelFileSpec(
              remotePath: file,
              localRelativePath: '$id/$file',
              bytes: body.length,
            ),
            ModelFileSpec(
              remotePath: 'tokenizer.json',
              localRelativePath: 'tokenizer.json',
              bytes: 4096,
            ),
          ],
        );

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('opennote-model-download');
      bytesA = List<int>.generate(4096, (index) => index % 251);
      bytesB = List<int>.generate(8192, (index) => (index * 3) % 251);
      variantA = variant('alpha', 'alpha.bin', bytesA);
      variantB = variant('beta', 'beta.bin', bytesB);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final path = request.uri.path;
        if (path.startsWith('/dead')) {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
          return;
        }
        final body = path.endsWith('/alpha.bin')
            ? bytesA
            : path.endsWith('/beta.bin')
            ? bytesB
            : path.endsWith('/tokenizer.json')
            ? List<int>.filled(4096, 7)
            : null;
        if (body == null) {
          request.response.statusCode = HttpStatus.notFound;
        } else {
          request.response.headers.contentLength = body.length;
          request.response.add(body);
        }
        await request.response.close();
      });
    });

    tearDown(() async {
      try {
        await server.close(force: true);
      } catch (_) {}
      // A previous failed attempt or the platform temp cleaner may already
      // have removed the directory; teardown must stay idempotent.
      try {
        if (await temp.exists()) await temp.delete(recursive: true);
      } catch (_) {}
    });

    LocalEmbeddingModel create({
      List<String>? mirrors,
      List<EmbeddingModelVariant>? variants,
      String? preferred,
      void Function(String)? onSelected,
    }) => LocalEmbeddingModel(
      temp,
      files: EmbeddingModelFiles(
        temp,
        variants: variants ?? [variantA, variantB],
      ),
      mirrors: mirrors ?? ['http://127.0.0.1:${server.port}'],
      preferredVariantId: preferred,
      onVariantSelected: onSelected,
    );

    test('downloads, validates and reports a ready model', () async {
      final model = create();
      final progress = <double>[];
      model.addListener(() => progress.add(model.progress));

      expect(await model.download(), isTrue);
      expect(model.state, LocalEmbeddingModelState.ready);
      expect(model.installed, isTrue);
      expect(model.installedVariant?.id, 'alpha');
      expect(model.progress, 1);
      expect(model.receivedBytes, model.totalBytes);
      expect(progress, isNotEmpty);
      expect(
        await File(
          '${temp.path}/models/embedding-gemma/alpha/alpha.bin',
        ).length(),
        bytesA.length,
      );
      expect(
        await File(
          '${temp.path}/models/embedding-gemma/tokenizer.json',
        ).length(),
        4096,
      );
    });

    test('switching selects a new variant and removes the old files', () async {
      String? selected;
      final model = create(onSelected: (id) => selected = id);
      expect(await model.download(), isTrue);
      expect(model.installedVariant?.id, 'alpha');

      model.selectVariant(variantB);
      expect(selected, 'beta');
      expect(model.state, LocalEmbeddingModelState.absent);
      expect(model.installedVariant?.id, 'alpha');

      expect(await model.download(), isTrue);
      await model.removeOtherVariants(keep: variantB);
      expect(model.installedVariant?.id, 'beta');
      expect(model.state, LocalEmbeddingModelState.ready);
      expect(
        File(
          '${temp.path}/models/embedding-gemma/alpha/alpha.bin',
        ).existsSync(),
        isFalse,
      );
      expect(
        File('${temp.path}/models/embedding-gemma/tokenizer.json').existsSync(),
        isTrue,
      );
    });

    test(
      'leaving with a pending choice resets to the installed variant',
      () async {
        final model = create();
        expect(await model.download(), isTrue);
        model.selectVariant(variantB);
        expect(model.selectedVariant.id, 'beta');
        expect(model.installed, isFalse);
        model.resetSelectionIfNotInstalled();
        expect(model.selectedVariant.id, 'alpha');
        expect(model.state, LocalEmbeddingModelState.ready);
      },
    );

    test('falls back to the next mirror', () async {
      final model = create(
        mirrors: [
          'http://127.0.0.1:${server.port}/dead',
          'http://127.0.0.1:${server.port}',
        ],
        variants: [variantA],
        preferred: 'alpha',
      );
      expect(await model.download(), isTrue);
      expect(model.installed, isTrue);
    });

    test('rejects a file whose SHA-256 does not match', () async {
      final bad = EmbeddingModelVariant(
        id: 'bad',
        label: 'bad',
        description: '',
        files: [
          ModelFileSpec(
            remotePath: 'alpha.bin',
            localRelativePath: 'bad/alpha.bin',
            bytes: bytesA.length,
            sha256: '0' * 64,
          ),
        ],
      );
      final model = create(variants: [bad], preferred: 'bad');
      expect(await model.download(), isFalse);
      expect(model.state, LocalEmbeddingModelState.error);
      expect(model.installed, isFalse);
    });

    test('reports a friendly error when every mirror fails', () async {
      final model = create(
        mirrors: ['http://127.0.0.1:${server.port}/dead'],
        variants: [variantA],
        preferred: 'alpha',
      );
      expect(await model.download(), isFalse);
      expect(model.state, LocalEmbeddingModelState.error);
      expect(model.error, contains('无法下载嵌入模型'));
    });

    test('delete removes the installed files', () async {
      final model = create(variants: [variantA], preferred: 'alpha');
      expect(await model.download(), isTrue);
      await model.delete();
      expect(model.state, LocalEmbeddingModelState.absent);
      expect(model.installed, isFalse);
    });

    test('cancel stops the transfer and leaves the model absent', () async {
      await server.close(force: true);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final body = bytesA;
        request.response.headers.contentLength = body.length;
        for (var offset = 0; offset < body.length; offset += 512) {
          final end = offset + 512 > body.length ? body.length : offset + 512;
          request.response.add(body.sublist(offset, end));
          await request.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        try {
          await request.response.close();
        } catch (_) {}
      });

      final model = create(variants: [variantA], preferred: 'alpha');
      final future = model.download();
      for (var i = 0; i < 100 && model.receivedBytes == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      model.cancel();
      expect(await future, isFalse);
      expect(model.state, LocalEmbeddingModelState.absent);
      expect(model.installed, isFalse);
    });
  });
}
