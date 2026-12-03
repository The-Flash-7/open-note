// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

class CommitmentSuggestion {
  const CommitmentSuggestion({
    required this.kind,
    required this.title,
    this.detail,
    this.at,
    this.confidence = 0.6,
    this.sourceQuote,
    this.sourceNoteId,
    this.sourceConversationId,
  });

  /// todo | reminder | calendar
  final String kind;
  final String title;
  final String? detail;
  final DateTime? at;
  final double confidence;
  final String? sourceQuote;
  final String? sourceNoteId;
  final String? sourceConversationId;

  bool get hasTime => at != null;

  Map<String, Object?> toJson() => {
    'kind': kind,
    'title': title,
    if (detail != null) 'detail': detail,
    if (at != null) 'at': at!.toIso8601String(),
    'confidence': confidence,
    if (sourceQuote != null) 'sourceQuote': sourceQuote,
    if (sourceNoteId != null) 'sourceNoteId': sourceNoteId,
    if (sourceConversationId != null)
      'sourceConversationId': sourceConversationId,
  };
}
