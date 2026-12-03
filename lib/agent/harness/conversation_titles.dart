// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../../core/text_tools.dart';

/// Naming rules for conversations.
///
/// A conversation is never left on the placeholder: the first user message
/// gives a deterministic title immediately, and the model may refine it later.
/// Keeping the rules in one place lets the history list, the backfill of older
/// conversations and the harness agree on what counts as "still automatic".
class ConversationTitles {
  ConversationTitles._();

  static const String placeholder = '新的对话';

  /// Deterministic, model-free title for [text].
  static String fallback(String text) {
    final normalized = TextTools.normalizeWhitespace(text);
    if (normalized.isEmpty) return placeholder;
    return TextTools.truncate(normalized, 18);
  }

  /// Whether [title] was produced by the app and may still be replaced by the
  /// model. A title the user renamed themselves is never overwritten.
  static bool isAutomatic(String title, String? firstUserMessage) {
    if (title == placeholder || title.trim().isEmpty) return true;
    if (firstUserMessage == null) return false;
    return title == fallback(firstUserMessage) ||
        title == TextTools.truncate(firstUserMessage, 30);
  }
}
