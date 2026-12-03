// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../core/json.dart';
import '../core/text_tools.dart';

enum NoteFormat { markdown, plainText, code }

enum NoteSourceType { manual, paste, url, file, audio, video, ai, import, cli }

class Note {
  const Note({
    required this.id,
    required this.title,
    required this.content,
    this.format = NoteFormat.markdown,
    this.language,
    this.summary,
    this.keywords = const [],
    this.categoryId,
    this.tags = const [],
    this.sourceUrl,
    this.sourceType = NoteSourceType.manual,
    this.sourceTitle,
    this.createdAt,
    this.updatedAt,
    this.wordCount = 0,
    this.isFavorite = false,
    this.isPinned = false,
    this.isDeleted = false,
    this.deletedAt,
    this.contentHash,
    this.meta = const {},
  });

  final String id;
  final String title;
  final String content;
  final NoteFormat format;
  final String? language;
  final String? summary;
  final List<String> keywords;

  /// Category id (the legacy column is still named `category`).
  final String? categoryId;
  final List<String> tags;
  final String? sourceUrl;
  final NoteSourceType sourceType;
  final String? sourceTitle;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final int wordCount;
  final bool isFavorite;
  final bool isPinned;
  final bool isDeleted;
  final DateTime? deletedAt;
  final String? contentHash;
  final Map<String, Object?> meta;

  DateTime get createdTime =>
      createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
  DateTime get updatedTime => updatedAt ?? createdTime;

  String get plainText {
    if (format != NoteFormat.markdown) return content;
    var text = content
        .replaceAll(RegExp(r'```[\s\S]*?```'), ' ')
        .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), ' ')
        .replaceAll(RegExp(r'\[([^\]]*)\]\([^)]*\)'), r'$1')
        .replaceAll(RegExp(r'[#>*_~`]'), ' ');
    return TextTools.normalizeWhitespace(text);
  }

  String get preview => TextTools.truncate(plainText, 180);

  int get estimatedTokens => TextTools.estimateTokens(content);

  Note copyWith({
    String? id,
    String? title,
    String? content,
    NoteFormat? format,
    Object? language = _unset,
    Object? summary = _unset,
    List<String>? keywords,
    Object? categoryId = _unset,
    List<String>? tags,
    Object? sourceUrl = _unset,
    NoteSourceType? sourceType,
    Object? sourceTitle = _unset,
    DateTime? createdAt,
    DateTime? updatedAt,
    int? wordCount,
    bool? isFavorite,
    bool? isPinned,
    bool? isDeleted,
    Object? deletedAt = _unset,
    Object? contentHash = _unset,
    Map<String, Object?>? meta,
  }) {
    return Note(
      id: id ?? this.id,
      title: title ?? this.title,
      content: content ?? this.content,
      format: format ?? this.format,
      language: language == _unset ? this.language : language as String?,
      summary: summary == _unset ? this.summary : summary as String?,
      keywords: keywords ?? this.keywords,
      categoryId: categoryId == _unset
          ? this.categoryId
          : categoryId as String?,
      tags: tags ?? this.tags,
      sourceUrl: sourceUrl == _unset ? this.sourceUrl : sourceUrl as String?,
      sourceType: sourceType ?? this.sourceType,
      sourceTitle: sourceTitle == _unset
          ? this.sourceTitle
          : sourceTitle as String?,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      wordCount: wordCount ?? this.wordCount,
      isFavorite: isFavorite ?? this.isFavorite,
      isPinned: isPinned ?? this.isPinned,
      isDeleted: isDeleted ?? this.isDeleted,
      deletedAt: deletedAt == _unset ? this.deletedAt : deletedAt as DateTime?,
      contentHash: contentHash == _unset
          ? this.contentHash
          : contentHash as String?,
      meta: meta ?? this.meta,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'title': title,
      'content': content,
      'format': format.name,
      'language': language,
      'summary': summary,
      'keywords': Json.encode(keywords),
      'category': categoryId,
      'tags': Json.encode(tags),
      'source_url': sourceUrl,
      'source_type': sourceType.name,
      'source_title': sourceTitle,
      'created_at': createdAt?.millisecondsSinceEpoch,
      'updated_at': updatedAt?.millisecondsSinceEpoch,
      'word_count': wordCount,
      'is_favorite': isFavorite ? 1 : 0,
      'pinned': isPinned ? 1 : 0,
      'is_deleted': isDeleted ? 1 : 0,
      'deleted_at': deletedAt?.millisecondsSinceEpoch,
      'content_hash': contentHash,
      'meta': Json.encode(meta),
    };
  }

  factory Note.fromMap(Map<String, Object?> map) {
    return Note(
      id: (map['id'] ?? '').toString(),
      title: (map['title'] ?? '').toString(),
      content: (map['content'] ?? '').toString(),
      format: NoteFormat.values.firstWhere(
        (f) => f.name == map['format'],
        orElse: () => NoteFormat.markdown,
      ),
      language: map['language'] as String?,
      summary: map['summary'] as String?,
      keywords: Json.decodeList(map['keywords'] as String?).cast<String>(),
      categoryId: map['category'] as String?,
      tags: Json.decodeList(map['tags'] as String?).cast<String>(),
      sourceUrl: map['source_url'] as String?,
      sourceType: NoteSourceType.values.firstWhere(
        (t) => t.name == map['source_type'],
        orElse: () => NoteSourceType.manual,
      ),
      sourceTitle: map['source_title'] as String?,
      createdAt: _date(map['created_at']),
      updatedAt: _date(map['updated_at']),
      wordCount: Json.asInt(map['word_count']) ?? 0,
      isFavorite: Json.asInt(map['is_favorite']) == 1,
      isPinned: Json.asInt(map['pinned']) == 1,
      isDeleted: Json.asInt(map['is_deleted']) == 1,
      deletedAt: _date(map['deleted_at']),
      contentHash: map['content_hash'] as String?,
      meta: Json.decodeMap(map['meta'] as String?),
    );
  }

  static DateTime? _date(Object? value) {
    final millis = Json.asInt(value);
    return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
  }
}

const _unset = Object();

class NoteSummary {
  const NoteSummary({
    required this.id,
    required this.title,
    required this.preview,
    this.summary,
    this.categoryId,
    this.tags = const [],
    this.updatedAt,
    this.createdAt,
    this.isFavorite = false,
    this.isPinned = false,
    this.isDeleted = false,
    this.format = NoteFormat.markdown,
    this.wordCount = 0,
    this.attachmentCount = 0,
  });

  final String id;
  final String title;
  final String preview;
  final String? summary;
  final String? categoryId;
  final List<String> tags;
  final DateTime? updatedAt;
  final DateTime? createdAt;
  final bool isFavorite;
  final bool isPinned;
  final bool isDeleted;
  final NoteFormat format;
  final int wordCount;
  final int attachmentCount;

  factory NoteSummary.fromNote(Note note, {int attachmentCount = 0}) {
    return NoteSummary(
      id: note.id,
      title: note.title,
      preview: note.preview,
      summary: note.summary,
      categoryId: note.categoryId,
      tags: note.tags,
      updatedAt: note.updatedAt,
      createdAt: note.createdAt,
      isFavorite: note.isFavorite,
      isPinned: note.isPinned,
      isDeleted: note.isDeleted,
      format: note.format,
      wordCount: note.wordCount,
      attachmentCount: attachmentCount,
    );
  }
}
