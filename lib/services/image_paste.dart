// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// A network image that has been downloaded and is ready to be stored as a
/// local attachment.
class DownloadedImage {
  const DownloadedImage({
    required this.bytes,
    required this.fileName,
    required this.mimeType,
  });

  final Uint8List bytes;
  final String fileName;
  final String mimeType;
}

/// Heuristics shared by the editor's paste path and its tests.
class ImagePasteSource {
  ImagePasteSource._();

  static const int maxDownloadBytes = 25 * 1024 * 1024;

  static final RegExp _imageExtension = RegExp(
    r'\.(png|jpe?g|gif|webp|bmp|svg|avif|heic|heif|tiff?)$',
    caseSensitive: false,
  );

  static bool isImagePath(String path) => _imageExtension.hasMatch(path.trim());

  /// True when a lone URL is likely an image rather than a normal page link.
  ///
  /// The editor still verifies the response's `Content-Type` before saving, so
  /// a false positive only costs one request and falls back to plain text.
  static bool looksLikeImageUrl(String raw) {
    final text = raw.trim();
    if (text.isEmpty || RegExp(r'\s').hasMatch(text)) return false;
    final uri = Uri.tryParse(text);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    if (uri.host.isEmpty) return false;

    if (_imageExtension.hasMatch(uri.path)) return true;

    final host = uri.host.toLowerCase();
    if (host.startsWith('img') ||
        host.startsWith('image') ||
        host.startsWith('pic') ||
        host.startsWith('photo')) {
      return true;
    }

    final path = uri.path.toLowerCase();
    if (RegExp(
      r'/(image|images|img|photo|photos|picture|pictures)/',
    ).hasMatch(path)) {
      return true;
    }

    final Map<String, String> query;
    try {
      query = Uri.splitQueryString(uri.query);
    } catch (_) {
      return false;
    }
    for (final key in const ['wx_fmt', 'format', 'fmt', 'image', 'img']) {
      final value = query[key]?.toLowerCase();
      if (value == null) continue;
      if (const {
        'png',
        'jpg',
        'jpeg',
        'gif',
        'webp',
        'bmp',
        'svg',
        'avif',
      }.contains(value)) {
        return true;
      }
    }
    return false;
  }

  /// Resolves text that is just a local file path (including Finder's
  /// `file://...` form) to an existing image.
  static String? localImagePath(String raw) {
    var text = raw.trim();
    if (text.isEmpty || text.contains('\n')) return null;
    if (text.length >= 2 &&
        ((text.startsWith('"') && text.endsWith('"')) ||
            (text.startsWith("'") && text.endsWith("'")))) {
      text = text.substring(1, text.length - 1).trim();
    }
    if (text.startsWith('file://')) {
      try {
        text = Uri.parse(text).toFilePath();
      } catch (_) {
        return null;
      }
    } else if (text.startsWith('~/')) {
      final home = Platform.environment['HOME'];
      if (home == null || home.isEmpty) return null;
      text = '$home${text.substring(1)}';
    }
    if (!isImagePath(text)) return null;
    return File(text).existsSync() ? text : null;
  }

  static String extensionForMime(String? mimeType) {
    final mime = mimeType?.split(';').first.trim().toLowerCase();
    return switch (mime) {
      'image/jpeg' || 'image/jpg' => 'jpg',
      'image/gif' => 'gif',
      'image/webp' => 'webp',
      'image/bmp' => 'bmp',
      'image/svg+xml' => 'svg',
      'image/avif' => 'avif',
      'image/heic' => 'heic',
      'image/heif' => 'heif',
      'image/tiff' => 'tiff',
      'image/x-icon' || 'image/vnd.microsoft.icon' => 'ico',
      _ => 'png',
    };
  }

  /// Downloads a URL only when the server says it is an image and the payload
  /// stays under [maxDownloadBytes]. Anything else returns null so the caller
  /// can paste the original text unchanged.
  static Future<DownloadedImage?> download(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    final client = http.Client();
    try {
      final request = http.Request('GET', uri)
        ..headers['Accept'] = 'image/*'
        ..headers['User-Agent'] = 'OpenNote/3.2';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 12));
      if (response.statusCode < 200 || response.statusCode >= 300) return null;

      final mimeType = response.headers['content-type']
          ?.split(';')
          .first
          .trim()
          .toLowerCase();
      if (mimeType == null || !mimeType.startsWith('image/')) return null;
      if (response.contentLength != null &&
          response.contentLength! > maxDownloadBytes) {
        return null;
      }

      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 20),
      )) {
        builder.add(chunk);
        if (builder.length > maxDownloadBytes) return null;
      }
      final bytes = builder.takeBytes();
      if (bytes.isEmpty) return null;

      final extension = extensionForMime(mimeType);
      final stamp = DateTime.now().millisecondsSinceEpoch;
      return DownloadedImage(
        bytes: bytes,
        fileName: 'pasted-image-$stamp.$extension',
        mimeType: mimeType,
      );
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }
}
