// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/services/image_paste.dart';

void main() {
  group('ImagePasteSource.isImagePath', () {
    test('accepts common image extensions case-insensitively', () {
      expect(ImagePasteSource.isImagePath('/tmp/a.png'), isTrue);
      expect(ImagePasteSource.isImagePath('/tmp/a.JPEG'), isTrue);
      expect(ImagePasteSource.isImagePath('/tmp/a.webp'), isTrue);
      expect(ImagePasteSource.isImagePath('/tmp/a.heic'), isTrue);
    });

    test('rejects non-image files', () {
      expect(ImagePasteSource.isImagePath('/tmp/a.pdf'), isFalse);
      expect(ImagePasteSource.isImagePath('/tmp/a.png.txt'), isFalse);
    });
  });

  group('ImagePasteSource.looksLikeImageUrl', () {
    test('accepts direct image URLs', () {
      expect(
        ImagePasteSource.looksLikeImageUrl(
          'https://cdn.example.com/2026/12/photo.png?x=1',
        ),
        isTrue,
      );
    });

    test('accepts image hosts without an extension', () {
      expect(
        ImagePasteSource.looksLikeImageUrl(
          'https://img0.baidu.com/it/u=669460355,761025750&fm=253&fmt=auto&app=138&f=JPEG?w=889&h=500',
        ),
        isTrue,
      );
    });

    test('rejects normal article links and non-URLs', () {
      expect(
        ImagePasteSource.looksLikeImageUrl('https://example.com/article/42'),
        isFalse,
      );
      expect(ImagePasteSource.looksLikeImageUrl('/tmp/a.png'), isFalse);
      expect(
        ImagePasteSource.looksLikeImageUrl('https://example.com/a b.png'),
        isFalse,
      );
    });
  });

  group('ImagePasteSource.localImagePath', () {
    test('resolves a plain path and a file URI', () async {
      final directory = await Directory.systemTemp.createTemp('opennote-paste');
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/pasted.png');
      await file.writeAsBytes([1, 2, 3]);

      expect(ImagePasteSource.localImagePath(file.path), file.path);
      expect(
        ImagePasteSource.localImagePath(Uri.file(file.path).toString()),
        file.path,
      );
    });

    test('rejects missing and non-image paths', () {
      expect(
        ImagePasteSource.localImagePath('/tmp/does-not-exist.png'),
        isNull,
      );
      expect(ImagePasteSource.localImagePath('/tmp/note.txt'), isNull);
    });
  });

  test('extensionForMime maps response types', () {
    expect(
      ImagePasteSource.extensionForMime('image/jpeg; charset=binary'),
      'jpg',
    );
    expect(ImagePasteSource.extensionForMime('image/svg+xml'), 'svg');
    expect(ImagePasteSource.extensionForMime('image/webp'), 'webp');
    expect(ImagePasteSource.extensionForMime(null), 'png');
  });
}
