// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../core/json.dart';

enum AttachmentKind { image, audio, video, file, transcript }

class Attachment {
  const Attachment({
    required this.id,
    required this.noteId,
    required this.kind,
    required this.path,
    this.fileName,
    this.mimeType,
    this.byteSize = 0,
    this.width,
    this.height,
    this.durationMs,
    this.createdAt,
    this.meta = const {},
  });

  final String id;
  final String noteId;
  final AttachmentKind kind;

  /// Absolute path on this device. Stored relative to the attachment root when
  /// possible so the note survives a data-directory move.
  final String path;
  final String? fileName;
  final String? mimeType;
  final int byteSize;
  final int? width;
  final int? height;
  final int? durationMs;
  final DateTime? createdAt;
  final Map<String, Object?> meta;

  bool get isImage => kind == AttachmentKind.image;

  Map<String, Object?> toMap() => {
    'id': id,
    'note_id': noteId,
    'kind': kind.name,
    'path': path,
    'file_name': fileName,
    'mime_type': mimeType,
    'byte_size': byteSize,
    'width': width,
    'height': height,
    'duration_ms': durationMs,
    'created_at': createdAt?.millisecondsSinceEpoch,
    'meta': Json.encode(meta),
  };

  factory Attachment.fromMap(Map<String, Object?> map) => Attachment(
    id: (map['id'] ?? '').toString(),
    noteId: (map['note_id'] ?? '').toString(),
    kind: AttachmentKind.values.firstWhere(
      (k) => k.name == map['kind'],
      orElse: () => AttachmentKind.file,
    ),
    path: (map['path'] ?? '').toString(),
    fileName: map['file_name'] as String?,
    mimeType: map['mime_type'] as String?,
    byteSize: Json.asInt(map['byte_size']) ?? 0,
    width: Json.asInt(map['width']),
    height: Json.asInt(map['height']),
    durationMs: Json.asInt(map['duration_ms']),
    createdAt: _date(map['created_at']),
    meta: Json.decodeMap(map['meta'] as String?),
  );

  static DateTime? _date(Object? value) {
    final millis = Json.asInt(value);
    return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
  }
}

class Artifact {
  const Artifact({
    required this.id,
    required this.kind,
    required this.title,
    this.mimeType,
    this.path,
    this.content,
    this.meta = const {},
  });

  final String id;
  final String kind;
  final String title;
  final String? mimeType;
  final String? path;
  final String? content;
  final Map<String, Object?> meta;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind,
    'title': title,
    if (mimeType != null) 'mimeType': mimeType,
    if (path != null) 'path': path,
    if (content != null) 'content': content,
    if (meta.isNotEmpty) 'meta': meta,
  };

  factory Artifact.fromJson(Map<String, Object?> json) => Artifact(
    id: (json['id'] ?? '').toString(),
    kind: (json['kind'] ?? 'file').toString(),
    title: (json['title'] ?? '').toString(),
    mimeType: json['mimeType'] as String?,
    path: json['path'] as String?,
    content: json['content'] as String?,
    meta: Json.asMap(json['meta']),
  );
}
