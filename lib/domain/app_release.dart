// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

/// A GitHub Release that may contain an installer for this machine.
class AppRelease {
  const AppRelease({
    required this.version,
    required this.name,
    required this.notes,
    required this.htmlUrl,
    required this.publishedAt,
    this.assetName = '',
    this.downloadUrl = '',
    this.assetSize = 0,
    this.assetDigest = '',
  });

  /// Version without the leading `v`, for example `3.1.0`.
  final String version;
  final String name;
  final String notes;
  final String htmlUrl;
  final DateTime publishedAt;

  /// The matched platform asset, or empty when the release only has a page.
  final String assetName;
  final String downloadUrl;
  final int assetSize;

  /// Lower-case hex SHA-256 of the matched asset, empty when GitHub does not
  /// publish one. Mirrors can be third-party, so this is the only thing that
  /// proves the bytes are the ones the release published.
  final String assetDigest;

  bool get hasInstaller => downloadUrl.isNotEmpty && assetName.isNotEmpty;

  /// GitHub tags are usually `v3.1.0`; the UI and comparator want `3.1.0`.
  static String normalizeVersion(String raw) {
    var value = raw.trim();
    if (value.startsWith('v') || value.startsWith('V')) {
      value = value.substring(1);
    }
    return value.split('+').first;
  }

  /// Parses the release object in the self-hosted `latest.json` feed.
  ///
  /// The feed uses a platform-keyed `downloads` map instead of guessing from
  /// asset names, so adding a platform does not require a client update. The
  /// legacy GitHub parser below stays in place for the fallback path.
  factory AppRelease.fromFeed(
    Map<String, Object?> json, {
    required String platformKey,
  }) {
    final tag = normalizeVersion(
      (json['version'] ?? json['tag_name'] ?? '').toString(),
    );
    final downloads = json['downloads'];
    Map<String, Object?>? asset;
    if (downloads is Map) {
      final selected = downloads[platformKey];
      if (selected is Map) {
        asset = selected.map((key, value) => MapEntry(key.toString(), value));
      }
    }
    final url = (asset?['url'] ?? '').toString().trim();
    final explicitName = (asset?['file'] ?? asset?['name'] ?? '')
        .toString()
        .trim();
    final uri = Uri.tryParse(url);
    final derivedName = uri != null && uri.pathSegments.isNotEmpty
        ? uri.pathSegments.last
        : '';
    final published = DateTime.tryParse(
      (json['published_at'] ?? '').toString(),
    );
    final name = (json['name'] ?? tag).toString().trim();
    final page = (json['page_url'] ?? json['html_url'] ?? '').toString().trim();
    final size = _asInt(asset?['size']);
    final digest = _digest(asset?['sha256'] ?? asset?['digest']);
    final assetName = explicitName.isEmpty ? derivedName : explicitName;
    // A self-hosted release with no size or digest is incomplete: don't offer
    // a download that can't be verified. The release page still remains usable.
    final hasVerifiedAsset =
        url.isNotEmpty && assetName.isNotEmpty && size > 0 && digest.isNotEmpty;
    return AppRelease(
      version: tag,
      name: name.isEmpty ? tag : name,
      notes: (json['notes'] ?? json['body'] ?? '').toString().trim(),
      htmlUrl: page,
      publishedAt: published ?? DateTime.fromMillisecondsSinceEpoch(0),
      assetName: hasVerifiedAsset ? assetName : '',
      downloadUrl: hasVerifiedAsset ? url : '',
      assetSize: size,
      assetDigest: digest,
    );
  }

  factory AppRelease.fromGitHub(
    Map<String, Object?> json, {
    required String assetExtension,
    required List<String> assetKeywords,
  }) {
    final tag = normalizeVersion((json['tag_name'] ?? '').toString());
    final assets = (json['assets'] as List<Object?>? ?? const [])
        .whereType<Map>()
        .map((asset) => asset.cast<String, Object?>())
        .toList();
    final asset = _bestAsset(assets, assetExtension, assetKeywords);
    final published = DateTime.tryParse(
      (json['published_at'] ?? '').toString(),
    );
    final name = (json['name'] ?? tag).toString().trim();
    return AppRelease(
      version: tag,
      name: name.isEmpty ? tag : name,
      notes: (json['body'] ?? '').toString().trim(),
      htmlUrl: (json['html_url'] ?? '').toString(),
      publishedAt: published ?? DateTime.fromMillisecondsSinceEpoch(0),
      assetName: (asset?['name'] ?? '').toString(),
      downloadUrl: (asset?['browser_download_url'] ?? '').toString(),
      assetSize: (asset?['size'] as num?)?.toInt() ?? 0,
      assetDigest: _digest(asset?['digest']),
    );
  }

  /// `digest` may be `sha256:abcdef…` or the bare hex value. Anything that
  /// is not a complete SHA-256 is ignored so it can never pass validation by
  /// accident.
  static String _digest(Object? raw) {
    var value = (raw ?? '').toString().trim().toLowerCase();
    if (value.startsWith('sha256:')) value = value.substring(7);
    return RegExp(r'^[0-9a-f]{64}$').hasMatch(value) ? value : '';
  }

  static int _asInt(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    return int.tryParse((raw ?? '').toString()) ?? 0;
  }

  /// Prefer an asset whose name contains every platform/architecture keyword.
  /// Release assets are named like `OpenNote-v3.1.0-mac_arm64.dmg`.
  static Map<String, Object?>? _bestAsset(
    List<Map<String, Object?>> assets,
    String extension,
    List<String> keywords,
  ) {
    final suffix = '.${extension.toLowerCase()}';
    final candidates = assets
        .where(
          (asset) =>
              (asset['name'] ?? '').toString().toLowerCase().endsWith(suffix),
        )
        .toList();
    for (final asset in candidates) {
      final name = (asset['name'] ?? '').toString().toLowerCase();
      if (_matchesKeywords(name, keywords)) return asset;
    }
    for (final asset in candidates) {
      final name = (asset['name'] ?? '').toString().toLowerCase();
      if (name.contains('universal')) return asset;
    }
    return candidates.isEmpty ? null : candidates.first;
  }

  static bool _matchesKeywords(String name, List<String> keywords) {
    for (final keyword in keywords) {
      if (name.contains(keyword)) continue;
      // Release assets use both spellings: x86_64 / amd64 and arm64 / aarch64.
      if (keyword == 'x86_64' &&
          (name.contains('amd64') || name.contains('x64'))) {
        continue;
      }
      if (keyword == 'arm64' && name.contains('aarch64')) continue;
      return false;
    }
    return true;
  }
}
