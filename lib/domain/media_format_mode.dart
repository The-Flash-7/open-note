// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

/// How much work the media importer does on a transcript.
///
/// The values are persisted in settings, so they stay stable strings rather
/// than enum indexes. `smart` was previously called `faithful`; the old value
/// is migrated on read so existing installations keep their choice.
abstract final class MediaFormatModes {
  MediaFormatModes._();

  /// Thorough rewrite: may reorder and rephrase while preserving facts.
  static const String smart = 'smart';

  /// Paragraph breaks only; the transcript text itself is untouched.
  static const String balanced = 'balanced';

  /// The raw transcript, with no extra processing.
  static const String verbatim = 'verbatim';

  static String normalize(String? value) => switch (value) {
    smart => smart,
    balanced => balanced,
    verbatim => verbatim,
    // The old name for the strongest level. Mapping it to `smart` keeps the
    // setting meaningful instead of silently falling back to 平衡.
    'faithful' => smart,
    _ => balanced,
  };
}
