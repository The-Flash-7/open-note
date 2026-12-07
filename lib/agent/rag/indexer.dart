// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/foundation.dart';

import '../../core/event_bus.dart';
import '../../core/json.dart';
import '../../core/logger.dart';
import '../../core/text_tools.dart';
import '../../data/database/chunk_dao.dart';
import '../../data/database/note_dao.dart';
import '../../domain/chunk.dart';
import '../../domain/note.dart';
import '../../services/embedding_client.dart';
import 'chunker.dart';

/// Progress of a full re-embedding pass after the user switches model variants.
class EmbeddingJobProgress {
  const EmbeddingJobProgress({
    required this.running,
    required this.done,
    required this.total,
  });

  static const idle = EmbeddingJobProgress(running: false, done: 0, total: 0);

  final bool running;
  final int done;
  final int total;

  double? get fraction =>
      total <= 0 ? null : (done / total).clamp(0.0, 1.0).toDouble();
}

/// Incrementally maintains the chunk table and its embeddings.
class NoteIndexer {
  NoteIndexer({
    required this.chunks,
    required this.notes,
    required this.embeddings,
    required this.events,
    this.chunker = const MarkdownChunker(),
  });

  final ChunkDao chunks;
  final NoteDao notes;
  final EmbeddingClient embeddings;
  final EventBus events;
  final MarkdownChunker chunker;

  Future<void> _tail = Future<void>.value();
  bool _embedding = false;

  /// Shown by the retrieval settings while a model switch re-embeds the corpus.
  final ValueNotifier<EmbeddingJobProgress> embeddingProgress = ValueNotifier(
    EmbeddingJobProgress.idle,
  );

  Future<void> indexNote(Note note, {bool force = false}) async {
    if (note.content.trim().isEmpty) {
      await chunks.deleteForNote(note.id);
      return;
    }
    final existing = await chunks.byNote(note.id);
    final existingHash = TextTools.sha256Hex(note.content);
    if (!force &&
        existing.isNotEmpty &&
        existing.first.contentHash == existingHash) {
      if (existing.any((c) => c.embedding == null)) {
        _scheduleEmbedding();
      }
      return;
    }

    final previousByHash = <String, List<double>>{
      for (final chunk in existing)
        if (chunk.contentHash != null && chunk.embedding != null)
          chunk.contentHash!: chunk.embedding!,
    };

    final drafts = chunker.chunk(note.content, noteTitle: note.title);
    final records = <NoteChunk>[];
    for (var i = 0; i < drafts.length; i++) {
      final draft = drafts[i];
      // The schema version is part of the hash: when chunk boundaries change,
      // every note is re-chunked once instead of silently keeping old rows.
      final hash = TextTools.sha256Hex(
        'v${MarkdownChunker.schemaVersion}\u0000${draft.heading}\u0000${draft.content}',
      );
      records.add(
        NoteChunk(
          id: '${note.id}:$i',
          noteId: note.id,
          ordinal: i,
          heading: draft.heading,
          content: draft.content,
          // The title is not always present as a heading in the body; adding it
          // here lets a literal title query hit every chunk of that note.
          ftsText: TextTools.toSearchText(
            '${note.title} ${draft.heading} ${draft.content}',
          ),
          tokenCount: draft.tokenCount,
          contentHash: hash,
          embedding: previousByHash[hash],
          embeddingModel: previousByHash.containsKey(hash)
              ? embeddings.modelName
              : null,
          createdAt: DateTime.now(),
        ),
      );
    }

    await chunks.replaceForNote(note.id, records);
    events.publish(
      DomainEvent(
        type: 'rag.indexed',
        payload: {'noteId': note.id, 'chunks': records.length},
      ),
    );
    if (records.any((r) => r.embedding == null)) {
      _scheduleEmbedding();
    }
  }

  Future<void> removeNote(String noteId) => chunks.deleteForNote(noteId);

  Future<int> indexAll({bool force = false, int? limit}) async {
    final all = await notes.allForIndexing(limit: limit ?? 10000);
    var processed = 0;
    for (final note in all) {
      await indexNote(note, force: force);
      processed++;
      // Yield to UI queries between writes; a full legacy library can be large.
      if (processed % 8 == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
    }
    return all.length;
  }

  void _scheduleEmbedding() {
    _tail = _tail.then((_) => _embedMissing()).catchError((
      Object error,
      StackTrace stack,
    ) {
      AppLogger.instance.warn(
        'rag',
        'Embedding queue failed',
        error: error,
        stackTrace: stack,
      );
    });
  }

  Future<int> embedMissing({int batchSize = 16}) {
    _tail = _tail.then((_) => _embedMissing(batchSize: batchSize));
    return _tail.then((_) => 0);
  }

  Future<void> _embedMissing({int batchSize = 16}) async {
    if (_embedding) return;
    _embedding = true;
    try {
      var processed = 0;
      while (processed < 512) {
        final missing = await chunks.missingEmbeddings(limit: batchSize);
        if (missing.isEmpty) break;
        // Contextual header, local variant: the note title and heading path are
        // prepended before embedding. It is cheap and deterministic, and keeps
        // a chunk from a note without an H1 from losing its topic.
        final vectors = await _embedRecords(missing);
        if (vectors == null || vectors.length != missing.length) break;
        for (var i = 0; i < missing.length; i++) {
          await chunks.setEmbedding(
            missing[i].id,
            vectors[i],
            embeddings.modelName,
          );
        }
        processed += missing.length;
      }
      if (processed > 0) {
        events.publish(
          DomainEvent(type: 'rag.embedded', payload: {'count': processed}),
        );
      }
    } catch (error, stack) {
      AppLogger.instance.warn(
        'rag',
        'Embedding batch failed',
        error: error,
        stackTrace: stack,
      );
    } finally {
      _embedding = false;
    }
  }

  /// Re-embeds every chunk with the currently selected model.
  ///
  /// Called after switching between the FP16 / INT8 / Q4 variants; the old
  /// vectors are not comparable across precisions, so they are cleared first.
  Future<void> rebuildAllEmbeddings() {
    _tail = _tail.then((_) => _rebuildAll()).catchError((
      Object error,
      StackTrace stack,
    ) {
      AppLogger.instance.warn(
        'rag',
        'Vector rebuild failed',
        error: error,
        stackTrace: stack,
      );
    });
    return _tail;
  }

  Future<void> _rebuildAll() async {
    if (_embedding) return;
    _embedding = true;
    try {
      await chunks.clearEmbeddings();
      final total = (await chunks.stats())['total'] ?? 0;
      var done = 0;
      embeddingProgress.value = EmbeddingJobProgress(
        running: true,
        done: 0,
        total: total,
      );
      while (done < total) {
        final missing = await chunks.missingEmbeddings(limit: 32);
        if (missing.isEmpty) break;
        final vectors = await _embedRecords(missing);
        if (vectors == null || vectors.length != missing.length) break;
        for (var i = 0; i < missing.length; i++) {
          await chunks.setEmbedding(
            missing[i].id,
            vectors[i],
            embeddings.modelName,
          );
        }
        done += missing.length;
        embeddingProgress.value = EmbeddingJobProgress(
          running: true,
          done: done,
          total: total,
        );
      }
      if (done > 0) {
        events.publish(
          DomainEvent(
            type: 'rag.embedded',
            payload: {'count': done, 'rebuilt': true},
          ),
        );
      }
    } finally {
      _embedding = false;
      final last = embeddingProgress.value;
      embeddingProgress.value = EmbeddingJobProgress(
        running: false,
        done: last.done,
        total: last.total,
      );
    }
  }

  Future<List<List<double>>?> _embedRecords(List<NoteChunk> missing) async {
    final titles = {
      for (final note in await notes.notesByIds(
        missing.map((chunk) => chunk.noteId).toSet(),
      ))
        note.id: note.title,
    };
    final texts = missing
        .map(
          (c) => [
            titles[c.noteId] ?? '',
            c.heading ?? '',
            c.content,
          ].where((part) => part.trim().isNotEmpty).join('\n'),
        )
        .toList();
    final vectors = await embeddings.embed(texts);
    if (vectors == null || vectors.length != missing.length) return null;
    return vectors;
  }

  Future<Map<String, int>> stats() => chunks.stats();

  static Map<String, Object?> debugInfo(Note note) => {
    'noteId': note.id,
    'chars': note.content.length,
    'tokens': Json.asInt(TextTools.estimateTokens(note.content)),
  };
}
