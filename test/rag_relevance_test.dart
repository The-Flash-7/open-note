// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/agent/rag/retriever.dart';

/// The numbers below are the real ones measured against the local
/// embeddinggemma-300m index, so the test fails if the gate drifts away from
/// the behaviour that removed the unrelated citations.
void main() {
  group('RAG relevance gate', () {
    test('a real note match stands out and its neighbours do not', () {
      const top = 0.665;
      const median = 0.511;
      expect(
        RagRelevance.accepts(
          cosine: 0.643,
          keywordRank: 1,
          bm25: -18.99,
          top: top,
          median: median,
        ),
        isTrue,
      );
      expect(
        RagRelevance.accepts(
          cosine: 0.665,
          keywordRank: 3,
          bm25: -5.71,
          top: top,
          median: median,
        ),
        isTrue,
      );
      // The unrelated notes that used to fill the list scored 0.55-0.58.
      expect(
        RagRelevance.accepts(
          cosine: 0.575,
          keywordRank: 5,
          bm25: -4.2,
          top: top,
          median: median,
        ),
        isFalse,
      );
      expect(
        RagRelevance.accepts(
          cosine: 0.557,
          keywordRank: 0,
          bm25: 0,
          top: top,
          median: median,
        ),
        isFalse,
      );
    });

    test('a short literal query is answered by the keyword leg', () {
      // "C→W 水下段是什么意思?" — the embedding is flat (margin 0.085), but the
      // note literally contains the term, so only that chunk is admitted.
      const top = 0.595;
      const median = 0.510;
      expect(
        RagRelevance.hasSignal(top: top, median: median, bestBm25: -11.96),
        isTrue,
      );
      expect(
        RagRelevance.accepts(
          cosine: 0.550,
          keywordRank: 1,
          bm25: -11.96,
          top: top,
          median: median,
        ),
        isTrue,
      );
      expect(
        RagRelevance.accepts(
          cosine: 0.546,
          keywordRank: 2,
          bm25: -7.78,
          top: top,
          median: median,
        ),
        isFalse,
      );
      expect(
        RagRelevance.accepts(
          cosine: 0.595,
          keywordRank: 0,
          bm25: 0,
          top: top,
          median: median,
        ),
        isFalse,
      );
    });

    test('weak fallback needs a gap and a lexical foothold', () {
      // A real-but-not-obvious match: ahead of the corpus, ahead of the
      // runner-up, and supported by a literal FTS hit.
      expect(
        RagRelevance.weakAllowed(
          top: 0.597,
          second: 0.565,
          median: 0.490,
          bestBm25: -7.5,
        ),
        isTrue,
      );
      // "现在是定投的好时候吗?" — the top two are 0.012 apart.
      expect(
        RagRelevance.weakAllowed(
          top: 0.665,
          second: 0.653,
          median: 0.511,
          bestBm25: -18.99,
        ),
        isFalse,
      );
      // "怎么做红烧肉" — a flat corpus and no literal hit.
      expect(
        RagRelevance.weakAllowed(
          top: 0.540,
          second: 0.509,
          median: 0.427,
          bestBm25: -3.37,
        ),
        isFalse,
      );
      // "一句话总结一下" — lexical support, but the top two are a tie.
      expect(
        RagRelevance.weakAllowed(
          top: 0.571,
          second: 0.553,
          median: 0.437,
          bestBm25: -7.74,
        ),
        isFalse,
      );
      // "周报怎么写" — semantic margin looks fine, no note contains it.
      expect(
        RagRelevance.weakAllowed(
          top: 0.574,
          second: 0.541,
          median: 0.451,
          bestBm25: 0,
        ),
        isFalse,
      );
    });

    test('moderate margins need a lexical foothold', () {
      // "怎么做红烧肉" — a generic README chunk scores 0.586 over a 0.441
      // median (margin 0.146), but no note contains 红烧肉.
      expect(
        RagRelevance.hasSignal(top: 0.586, median: 0.441, bestBm25: -3.37),
        isFalse,
      );
      // "你好" — margin 0.157, but nothing literal matched the library.
      expect(
        RagRelevance.hasSignal(top: 0.540, median: 0.383, bestBm25: 0),
        isFalse,
      );
      // "周报怎么写" — same shape as 你好, still no note.
      expect(
        RagRelevance.hasSignal(top: 0.600, median: 0.465, bestBm25: 0),
        isFalse,
      );
      // "Flutter 怎么构建 macOS" — margin 0.267 clears the strong tier even
      // though the lexical hit is weak (-4.47).
      expect(
        RagRelevance.hasSignal(top: 0.736, median: 0.469, bestBm25: -4.47),
        isTrue,
      );
    });

    test('a question no note covers returns no evidence at all', () {
      expect(
        RagRelevance.hasSignal(top: 0.522, median: 0.428, bestBm25: -1.89),
        isFalse,
      );
      expect(
        RagRelevance.hasSignal(top: 0.614, median: 0.503, bestBm25: -7.13),
        isFalse,
      );
    });

    test(
      'lexical rank nudges near-ties, a clearly closer chunk still wins',
      () {
        final lexical = RagRelevance.score(cosine: 0.643, keywordRank: 1);
        final close = RagRelevance.score(cosine: 0.665, keywordRank: 3);
        final closer = RagRelevance.score(cosine: 0.72, keywordRank: 0);
        // The exact match may edge out a chunk 0.02 closer...
        expect(lexical, greaterThan(close));
        // ...but not one that is clearly closer.
        expect(closer, greaterThan(lexical));
      },
    );
  });
}
