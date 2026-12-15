// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

/// An announcement published through the self-hosted `latest.json` feed.
///
/// The server controls the content; this model only gives every announcement
/// a stable identity and the two acknowledgements the UI offers:
///
/// * 「知道了」 remembers `id + version`, so rewriting the same announcement
///   with a new version can surface it again.
/// * 「不再提醒」 remembers only the identity, so that announcement stays
///   hidden across future versions.
class AppAnnouncement {
  const AppAnnouncement({
    required this.identity,
    required this.title,
    required this.body,
    this.id = '',
    this.version = '',
    this.publishedAt,
    this.expiresAt,
  });

  /// Stable feed identity: `id` when present, otherwise `version`.
  final String identity;
  final String id;
  final String version;
  final String title;
  final String body;
  final DateTime? publishedAt;
  final DateTime? expiresAt;

  /// The persisted key for the lighter 「知道了」 action. It intentionally
  /// includes the feed version so a materially updated announcement can be
  /// shown again without removing the user's previous acknowledgement.
  String get acknowledgementKey {
    if (version.isEmpty) return identity;
    if (id.isEmpty) return version;
    return '$id@$version';
  }

  bool isActiveAt(DateTime now) {
    final expiry = expiresAt;
    if (expiry != null && !expiry.isAfter(now)) return false;
    return true;
  }

  /// Returns null when the feed entry has no usable identity/title/body.
  /// An announcement must carry an `id` or a `version`; anonymous notices
  /// would be impossible to deduplicate and would nag on every launch.
  static AppAnnouncement? tryParse(Map<String, Object?> json) {
    final id = (json['id'] ?? '').toString().trim();
    final version = (json['version'] ?? '').toString().trim();
    final identity = id.isNotEmpty ? id : version;
    if (identity.isEmpty) return null;
    final title = (json['title'] ?? '').toString().trim();
    final body = (json['body'] ?? json['markdown'] ?? '').toString().trim();
    if (title.isEmpty && body.isEmpty) return null;
    return AppAnnouncement(
      identity: identity,
      id: id,
      version: version,
      title: title,
      body: body,
      publishedAt: _date(json['published_at']),
      expiresAt: _date(json['expires_at']),
    );
  }

  static DateTime? _date(Object? raw) {
    final text = (raw ?? '').toString().trim();
    if (text.isEmpty) return null;
    return DateTime.tryParse(text);
  }
}
