// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'app_announcement.dart';
import 'app_release.dart';

/// One completed update check: an optional newer release plus any active
/// announcements from the same self-hosted feed.
class UpdateCheckResult {
  const UpdateCheckResult({
    this.release,
    this.announcements = const [],
    this.usedFallback = false,
  });

  final AppRelease? release;
  final List<AppAnnouncement> announcements;

  /// True when the self-hosted feed was unreachable and the legacy GitHub
  /// Releases endpoint supplied the release instead.
  final bool usedFallback;
}
