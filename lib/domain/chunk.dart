// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:math' as math;
import 'dart:typed_data';

class NoteChunk {
  const NoteChunk({
    required this.id,
    required this.noteId,
    required this.ordinal,
    required this.content,
    this.heading,
    this.ftsText,
    this.tokenCount = 0,
    this.contentHash,
    this.embedding,
    this.embeddingModel,
    this.createdAt,
  });

  final String id;
  final String noteId;
  final int ordinal;
  final String content;
  final String? heading;
  final String? ftsText;
  final int tokenCount;
  final String? contentHash;
  final List<double>? embedding;
  final String? embeddingModel;
  final DateTime? createdAt;

  Map<String, Object?> toMap({bool includeEmbedding = true}) => {
    'id': id,
    'note_id': noteId,
    'ordinal': ordinal,
    'heading': heading,
    'content': content,
    'fts_text': ftsText,
    'token_count': tokenCount,
    'content_hash': contentHash,
    if (includeEmbedding) 'embedding': EmbeddingBlob.encode(embedding),
    'embedding_model': embeddingModel,
    'created_at': createdAt?.millisecondsSinceEpoch,
  };

  factory NoteChunk.fromMap(Map<String, Object?> map) => NoteChunk(
    id: (map['id'] ?? '').toString(),
    noteId: (map['note_id'] ?? '').toString(),
    ordinal: (map['ordinal'] as num?)?.toInt() ?? 0,
    content: (map['content'] ?? '').toString(),
    heading: map['heading'] as String?,
    ftsText: map['fts_text'] as String?,
    tokenCount: (map['token_count'] as num?)?.toInt() ?? 0,
    contentHash: map['content_hash'] as String?,
    embedding: map['embedding'] is Uint8List
        ? EmbeddingBlob.decode(map['embedding'] as Uint8List)
        : null,
    embeddingModel: map['embedding_model'] as String?,
    createdAt: map['created_at'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            (map['created_at'] as num).toInt(),
          ),
  );
}

class EmbeddingBlob {
  EmbeddingBlob._();

  static Uint8List? encode(List<double>? values) {
    if (values == null || values.isEmpty) return null;
    final data = Float32List.fromList(values);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  static List<double> decode(Uint8List bytes) {
    final data = bytes.buffer.asFloat32List(
      bytes.offsetInBytes,
      bytes.lengthInBytes ~/ 4,
    );
    return data.toList(growable: false);
  }

  static double cosine(List<double> a, List<double> b) {
    if (a.length != b.length || a.isEmpty) return 0;
    var dot = 0.0;
    var normA = 0.0;
    var normB = 0.0;
    for (var i = 0; i < a.length; i++) {
      dot += a[i] * b[i];
      normA += a[i] * a[i];
      normB += b[i] * b[i];
    }
    if (normA == 0 || normB == 0) return 0;
    return dot / (math.sqrt(normA) * math.sqrt(normB));
  }
}
