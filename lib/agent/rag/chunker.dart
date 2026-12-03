// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../../core/text_tools.dart';

class ChunkDraft {
  const ChunkDraft({
    required this.heading,
    required this.content,
    required this.tokenCount,
  });

  final String heading;
  final String content;
  final int tokenCount;
}

/// Structure-aware Markdown chunker.
///
/// Chunks are small enough for the embedding model (the local
/// embeddinggemma-300m truncates at 512 tokens, and the estimate below is
/// deliberately conservative) and follow heading boundaries when a section is
/// worth keeping on its own. Small neighbouring sections stay together so a
/// short note does not turn into a dozen 60-character fragments.
///
/// The chunk table stores the result. Bump [schemaVersion] whenever the
/// boundaries change so the indexer re-chunks existing notes instead of
/// keeping stale rows.
class MarkdownChunker {
  const MarkdownChunker({
    this.maxTokens = 420,
    this.overlapTokens = 60,
    this.minTokens = 140,
  });

  /// Part of the content hash: changing it forces a one-time reindex.
  static const int schemaVersion = 2;

  final int maxTokens;
  final int overlapTokens;

  /// A section shorter than this is merged with its neighbours. Without it a
  /// note made of one-line headings becomes uselessly small chunks.
  final int minTokens;

  List<ChunkDraft> chunk(String content, {String? noteTitle}) {
    final blocks = _blocks(content);
    if (blocks.isEmpty) {
      return [
        ChunkDraft(
          heading: noteTitle ?? '',
          content: content.trim(),
          tokenCount: TextTools.estimateTokens(content),
        ),
      ];
    }

    final chunks = <ChunkDraft>[];
    final buffer = <_Block>[];
    var bufferTokens = 0;
    var heading = '';

    void emit() {
      if (buffer.isEmpty) return;
      final text = buffer.map((b) => b.text).join('\n\n').trim();
      if (text.isNotEmpty) {
        chunks.add(
          ChunkDraft(
            heading: heading,
            content: text,
            tokenCount: TextTools.estimateTokens(text),
          ),
        );
      }
    }

    void clear() {
      buffer.clear();
      bufferTokens = 0;
      heading = '';
    }

    void flush({bool carryOverlap = true}) {
      emit();
      if (!carryOverlap) {
        clear();
        return;
      }
      // Carry the trailing blocks as overlap. A heading block is never carried:
      // the next chunk would otherwise open with a heading that is not its own.
      final overlap = <_Block>[];
      var tokens = 0;
      for (final block in buffer.reversed) {
        if (block.isHeading) break;
        if (tokens + block.tokens > overlapTokens) break;
        overlap.insert(0, block);
        tokens += block.tokens;
      }
      buffer
        ..clear()
        ..addAll(overlap);
      bufferTokens = tokens;
      heading = overlap.isEmpty ? '' : overlap.first.heading;
    }

    for (final block in blocks) {
      final boundary = block.isHeading;
      // Only break on a heading when the current section is substantial.
      if (boundary && bufferTokens >= minTokens) {
        flush(carryOverlap: false);
      }
      if (block.tokens > maxTokens) {
        flush(carryOverlap: false);
        for (final piece in _splitOversized(block.text)) {
          chunks.add(
            ChunkDraft(
              heading: block.heading,
              content: piece,
              tokenCount: TextTools.estimateTokens(piece),
            ),
          );
        }
        clear();
        continue;
      }
      if (bufferTokens + block.tokens > maxTokens && buffer.isNotEmpty) {
        // Do not carry overlap into a new section: the next chunk would open
        // with the old section's tail instead of its own heading.
        flush(carryOverlap: !block.isHeading);
      }
      if (buffer.isEmpty) heading = block.heading;
      buffer.add(block);
      bufferTokens += block.tokens;
    }
    flush(carryOverlap: false);
    return chunks;
  }

  List<_Block> _blocks(String content) {
    final lines = content.split('\n');
    final blocks = <_Block>[];
    final current = StringBuffer();
    final headings = <int, String>{};
    var inFence = false;

    void flush() {
      final text = current.toString().trim();
      if (text.isEmpty) {
        current.clear();
        return;
      }
      final path = [
        for (final entry
            in headings.entries.toList()
              ..sort((a, b) => a.key.compareTo(b.key)))
          if (entry.value.isNotEmpty) entry.value,
      ].join(' › ');
      blocks.add(_Block(text: text, heading: path));
      current.clear();
    }

    for (final line in lines) {
      if (line.trimLeft().startsWith('```')) {
        inFence = !inFence;
        current.writeln(line);
        continue;
      }
      if (!inFence) {
        final match = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(line);
        if (match != null) {
          flush();
          final level = match.group(1)!.length;
          headings.removeWhere((key, _) => key >= level);
          headings[level] = match.group(2)!.trim();
          current.writeln(line);
          continue;
        }
        if (line.trim().isEmpty) {
          flush();
          continue;
        }
      }
      current.writeln(line);
    }
    flush();
    return blocks;
  }

  List<String> _splitOversized(String text) {
    final sentences = text.split(RegExp(r'(?<=[。！？.!?])\s*'));
    final result = <String>[];
    final buffer = StringBuffer();
    var tokens = 0;
    for (final sentence in sentences) {
      final value = sentence.trim();
      if (value.isEmpty) continue;
      final sentenceTokens = TextTools.estimateTokens(value);
      if (tokens + sentenceTokens > maxTokens && buffer.isNotEmpty) {
        result.add(buffer.toString().trim());
        buffer.clear();
        tokens = 0;
      }
      if (sentenceTokens > maxTokens) {
        result.addAll(_splitByLength(value));
        continue;
      }
      buffer.writeln(value);
      tokens += sentenceTokens;
    }
    if (buffer.isNotEmpty) result.add(buffer.toString().trim());
    return result;
  }

  List<String> _splitByLength(String text) {
    final result = <String>[];
    const step = 1400;
    for (var i = 0; i < text.length; i += step) {
      result.add(
        text.substring(i, i + step > text.length ? text.length : i + step),
      );
    }
    return result;
  }
}

class _Block {
  _Block({required this.text, required this.heading});
  final String text;
  final String heading;
  int get tokens => TextTools.estimateTokens(text);

  bool get isHeading => RegExp(r'^#{1,6}\s').hasMatch(text);
}
