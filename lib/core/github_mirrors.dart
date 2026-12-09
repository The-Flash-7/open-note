// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

/// Mirrors for the GitHub endpoints OpenNote needs at runtime.
///
/// Background: `api.github.com` and release downloads are unreachable from
/// mainland China without a proxy. gh-proxy style mirrors forward both, but
/// they are third-party services: they can rate-limit, change paths or vanish,
/// so every call must keep a direct fallback and verify what it downloaded.
class GithubMirrors {
  const GithubMirrors._();

  /// Prefixes that forward `api.github.com` JSON.
  ///
  /// Only gh-proxy accepts API paths today; ghfast.top and ghproxy.net answer
  /// API requests with `403 Invalid input`, so they must not be used here.
  static const List<String> api = ['https://gh-proxy.com/'];

  /// Prefixes that forward release asset downloads. All of them honour
  /// `Range`, which is what makes resuming a half-finished installer work.
  static const List<String> downloads = [
    'https://ghfast.top/',
    'https://gh-proxy.com/',
    'https://ghproxy.net/',
  ];

  static bool isApiUrl(Uri uri) =>
      uri.scheme == 'https' && uri.host == 'api.github.com';

  static bool isReleaseAsset(String url) =>
      url.startsWith('https://github.com/') &&
      url.contains('/releases/download/');

  /// Mirror-prefixed candidates for [uri], in the order they should be tried.
  static List<String> apiCandidates(Uri uri, {List<String>? mirrors}) {
    final prefixes = mirrors ?? (isApiUrl(uri) ? api : const <String>[]);
    return [for (final prefix in prefixes) '$prefix${uri.toString()}'];
  }

  static List<String> downloadCandidates(String url, {List<String>? mirrors}) {
    final prefixes =
        mirrors ?? (isReleaseAsset(url) ? downloads : const <String>[]);
    return [for (final prefix in prefixes) '$prefix$url'];
  }
}
