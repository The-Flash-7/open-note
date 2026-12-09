// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/agent/memory/memory_dedupe.dart';
import 'package:open_note/domain/memory.dart';

void main() {
  group('clusterByCompleteLinkage', () {
    test('never chains through a memory that touches two topics', () {
      // 0 and 2 are the same claim; 1 bridges both but is closer to 0. Single
      // linkage would return one group of three (this is exactly what the 77
      // real memories did at 0.85).
      final groups = clusterByCompleteLinkage(
        count: 3,
        similarity: (a, b) => switch ((a, b)) {
          (0, 1) => 0.86,
          (1, 0) => 0.86,
          (0, 2) => 0.90,
          (2, 0) => 0.90,
          (1, 2) => 0.70,
          (2, 1) => 0.70,
          _ => 1.0,
        },
        threshold: 0.85,
      );
      expect(groups.first, [0, 2]);
      expect(groups.last, [1]);
    });

    test('groups pairwise-similar members together', () {
      final groups = clusterByCompleteLinkage(
        count: 3,
        similarity: (a, b) => a == b ? 1.0 : 0.9,
        threshold: 0.85,
      );
      expect(groups, hasLength(1));
      expect(groups.first.toSet(), {0, 1, 2});
    });

    test('handles empty and single inputs', () {
      expect(
        clusterByCompleteLinkage(
          count: 0,
          similarity: (a, b) => 1,
          threshold: 0.85,
        ),
        isEmpty,
      );
      expect(
        clusterByCompleteLinkage(
          count: 1,
          similarity: (a, b) => 1,
          threshold: 0.85,
        ),
        [
          [0],
        ],
      );
    });
  });

  group('combineMemoryContent', () {
    test('keeps the version that already covers the other', () {
      final merged = combineMemoryContent([
        '偏好一句话式简洁回答。',
        '偏好一句话式简洁回答。用户喜欢先给结论，再补细节。',
      ]);
      expect(merged, '偏好一句话式简洁回答。用户喜欢先给结论，再补细节。');
    });

    test('unions unique sentences instead of repeating paragraphs', () {
      final merged = combineMemoryContent(['称呼用户为「哥哥」。', '改称呼需用户明确指示。']);
      expect(merged, '称呼用户为「哥哥」。改称呼需用户明确指示。');
      expect('称呼用户为「哥哥」。'.allMatches(merged).length, 1);
      expect('改称呼需用户明确指示。'.allMatches(merged).length, 1);
    });

    test('drops duplicate sentences across parts', () {
      final merged = combineMemoryContent(['答完先给结论。再列数据。', '再列数据。最后附来源。']);
      expect(merged, '答完先给结论。再列数据。最后附来源。');
    });

    test('handles empty input', () {
      expect(combineMemoryContent(const []), '');
      expect(combineMemoryContent(const ['  ']), '');
    });
  });

  test('recommended keeper is the most-used memory', () {
    Memory memory(String id, {int access = 0, double importance = 0.5}) =>
        Memory(
          id: id,
          layer: MemoryLayer.semantic,
          kind: MemoryKind.preference,
          title: id,
          content: id,
          accessCount: access,
          importance: importance,
        );
    final group = MemoryDuplicateGroup(
      kind: MemoryKind.preference,
      memories: [
        memory('a', access: 2, importance: 0.9),
        memory('b', access: 9, importance: 0.3),
        memory('c', access: 2, importance: 0.1),
      ],
    );
    expect(group.recommended.id, 'b');
  });
}
