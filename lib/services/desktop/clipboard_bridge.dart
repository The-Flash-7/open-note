// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:io';

import 'package:flutter/services.dart';

import '../../core/logger.dart';

/// One image copied to the system clipboard.
class ClipboardImage {
  const ClipboardImage({
    required this.bytes,
    required this.fileName,
    this.mimeType,
  });

  final Uint8List bytes;
  final String fileName;
  final String? mimeType;
}

/// What the pasteboard currently holds that a Markdown note can use.
///
/// Flutter's text clipboard only exposes plain text, so images and files copied
/// in Finder or from another app need a small native bridge. Platforms without
/// the bridge simply return an empty payload and fall back to text paste.
class ClipboardPayload {
  const ClipboardPayload({
    this.images = const <ClipboardImage>[],
    this.filePaths = const <String>[],
  });

  final List<ClipboardImage> images;
  final List<String> filePaths;

  bool get hasImages => images.isNotEmpty || filePaths.isNotEmpty;
}

class ClipboardBridge {
  const ClipboardBridge();

  static const MethodChannel _channel = MethodChannel(
    'net.zsdn.opennote/system',
  );

  Future<ClipboardPayload> read() async {
    if (!Platform.isMacOS) return const ClipboardPayload();
    try {
      final result = await _channel.invokeMethod<Map<Object?, Object?>>(
        'readClipboard',
      );
      if (result == null) return const ClipboardPayload();

      final images = <ClipboardImage>[];
      final rawImages = result['images'];
      if (rawImages is List) {
        for (final item in rawImages) {
          if (item is! Map) continue;
          final bytes = item['bytes'];
          if (bytes is! Uint8List || bytes.isEmpty) continue;
          images.add(
            ClipboardImage(
              bytes: bytes,
              fileName: item['name']?.toString() ?? 'pasted-image.png',
              mimeType: item['mimeType']?.toString(),
            ),
          );
        }
      }

      final paths = <String>[];
      final rawFiles = result['files'];
      if (rawFiles is List) {
        for (final item in rawFiles) {
          final path = item?.toString();
          if (path != null && path.isNotEmpty) paths.add(path);
        }
      }
      return ClipboardPayload(images: images, filePaths: paths);
    } on MissingPluginException {
      return const ClipboardPayload();
    } on PlatformException catch (error) {
      AppLogger.instance.warn(
        'clipboard',
        'Reading clipboard media failed',
        error: error,
      );
      return const ClipboardPayload();
    }
  }
}
