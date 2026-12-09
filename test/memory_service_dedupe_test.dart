// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/agent/memory/memory_dedupe.dart';
import 'package:open_note/agent/memory/memory_service.dart';
import 'package:open_note/core/event_bus.dart';
import 'package:open_note/data/database/app_database.dart';
import 'package:open_note/data/database/memory_dao.dart';
import 'package:open_note/domain/memory.dart';

/// Returns hand-written vectors so the tests exercise the real cosine +
/// threshold path without starting the local embedding engine.
class _MapEmbedder implements MemoryEmbedder {
  _MapEmbedder(this.vectors);

  final Map<String, List<double>> vectors;
  int calls = 0;

  @override
  String get model => 'fake-embedding';

  @override
  Future<List<List<double>>?> embed(List<String> texts) async {
    calls++;
    return [
      for (final text in texts) vectors[text] ?? const [0.0, 1.0],
    ];
  }
}

MemoryCandidate _candidate(
  String title,
  String content, {
  MemoryKind kind = MemoryKind.preference,
  String? mergeIntoId,
}) => MemoryCandidate(
  kind: kind,
  title: title,
  content: content,
  confidence: 0.8,
  importance: 0.7,
  mergeIntoId: mergeIntoId,
);

void main() {
  late Directory directory;
  late AppDatabase database;
  late MemoryDao dao;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('opennote_memdedup_');
    database = await AppDatabase.open(overridePath: directory.path);
    dao = MemoryDao(database);
  });

  tearDown(() async {
    await database.close();
    await directory.delete(recursive: true);
  });

  MemoryService buildService(MemoryEmbedder? embedder) =>
      MemoryService(dao: dao, events: EventBus(), embedder: embedder);

  test('near-identical claim is merged instead of inserted', () async {
    final service = buildService(
      _MapEmbedder({
        '称呼用户为哥哥：叫你哥哥': [1, 0],
        '称呼哥哥：叫你哥哥': [1, 0],
      }),
    );
    final first = await service.remember([_candidate('称呼用户为哥哥', '叫你哥哥')]);
    expect(await dao.count(status: MemoryStatus.active), 1);

    final second = await service.remember([_candidate('称呼哥哥', '叫你哥哥')]);
    expect(await dao.count(status: MemoryStatus.active), 1);
    expect(second.single.id, first.single.id);
    final stored = await dao.get(first.single.id);
    expect(stored!.meta['mergeCount'], 2);
  });

  test('a different claim at the same kind is kept separate', () async {
    final service = buildService(
      _MapEmbedder({
        '称呼用户为哥哥：叫你哥哥': [1, 0],
        '偏好简洁：一句话回答': [0, 1],
      }),
    );
    await service.remember([_candidate('称呼用户为哥哥', '叫你哥哥')]);
    await service.remember([_candidate('偏好简洁', '一句话回答')]);
    expect(await dao.count(status: MemoryStatus.active), 2);
  });

  test('mergeIntoId from the extractor updates that memory', () async {
    final service = buildService(
      _MapEmbedder({
        '称呼用户为哥哥：叫你哥哥': [1, 0],
        '称呼改为哥哥：用户要求叫哥哥': [1, 0],
      }),
    );
    final first = await service.remember([_candidate('称呼用户为哥哥', '叫你哥哥')]);
    final target = first.single.id;

    await service.remember([
      _candidate('称呼改为哥哥', '用户要求叫哥哥', mergeIntoId: target),
    ]);
    expect(await dao.count(status: MemoryStatus.active), 1);
    final stored = await dao.get(target);
    expect(stored!.content, contains('叫你哥哥'));
    expect(stored.content, contains('用户要求叫哥哥'));
  });

  test('mergeIntoId of another kind is ignored', () async {
    final service = buildService(
      _MapEmbedder({
        '用户喜欢简洁：越短越好': [1, 0],
        '用户住在北京：常驻北京': [0, 1],
      }),
    );
    final fact = await service.remember([
      _candidate('用户住在北京', '常驻北京', kind: MemoryKind.fact),
    ]);
    await service.remember([
      _candidate(
        '用户喜欢简洁',
        '越短越好',
        kind: MemoryKind.preference,
        mergeIntoId: fact.single.id,
      ),
    ]);
    expect(await dao.count(status: MemoryStatus.active), 2);
  });

  test(
    'a 0.80–0.93 match is stored but flagged as suspected duplicate',
    () async {
      final service = buildService(
        _MapEmbedder({
          '甲：内容甲': [1, 0],
          '乙：内容乙': [0.9, 0.435],
        }),
      );
      final first = await service.remember([_candidate('甲', '内容甲')]);
      final second = await service.remember([_candidate('乙', '内容乙')]);
      expect(await dao.count(status: MemoryStatus.active), 2);
      expect(second.single.meta['dupOf'], first.single.id);
    },
  );

  test(
    'duplicateGroups does not chain two clusters through one memory',
    () async {
      // 0°, 31°, 62°: neighbours are 0.857 apart, the ends only 0.469.
      final service = buildService(
        _MapEmbedder({
          '甲：内容甲': [1, 0],
          '乙：内容乙': [0.857, 0.515],
          '丙：内容丙': [0.469, 0.883],
        }),
      );
      await dao.upsert(
        Memory(
          id: 'a',
          layer: MemoryLayer.semantic,
          kind: MemoryKind.preference,
          title: '甲',
          content: '内容甲',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );
      await dao.upsert(
        Memory(
          id: 'b',
          layer: MemoryLayer.semantic,
          kind: MemoryKind.preference,
          title: '乙',
          content: '内容乙',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );
      await dao.upsert(
        Memory(
          id: 'c',
          layer: MemoryLayer.semantic,
          kind: MemoryKind.preference,
          title: '丙',
          content: '内容丙',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );

      final groups = await service.duplicateGroups();
      expect(groups, hasLength(1));
      expect(groups.single.memories.map((m) => m.id).toSet(), {'a', 'b'});
    },
  );

  test('same normalized title merges even without embeddings', () async {
    // The exact pair the running app produced: a tool write and the extractor
    // disagreeing only on the colon.
    final service = buildService(null);
    await service.remember([_candidate('喜欢的颜色：天蓝色', '用户喜欢天蓝色。')]);
    await service.remember([_candidate('喜欢的颜色是天蓝色', '用户明确表示喜欢天蓝色。')]);
    expect(await dao.count(status: MemoryStatus.active), 1);
    final stored = await dao.list(status: MemoryStatus.active);
    expect(stored.single.content, contains('用户喜欢天蓝色。'));
    expect(stored.single.content, contains('用户明确表示喜欢天蓝色。'));
  });

  test(
    'without embeddings the lexical fallback still merges verbatim text',
    () async {
      final service = buildService(null);
      await service.remember([_candidate('称呼哥哥', '叫你哥哥')]);
      await service.remember([_candidate('称呼哥哥', '叫你哥哥')]);
      expect(await dao.count(status: MemoryStatus.active), 1);
    },
  );

  test('merge() archives the other memories and unions their tags', () async {
    final service = buildService(_MapEmbedder(const {}));
    final now = DateTime.now();
    await dao.upsert(
      Memory(
        id: 'keep',
        layer: MemoryLayer.semantic,
        kind: MemoryKind.preference,
        title: '称呼',
        content: '叫你哥哥。',
        tags: const ['称呼'],
        createdAt: now,
        updatedAt: now,
      ),
    );
    await dao.upsert(
      Memory(
        id: 'drop',
        layer: MemoryLayer.semantic,
        kind: MemoryKind.preference,
        title: '改称呼',
        content: '改称呼需明确指示。',
        tags: const ['称呼', '规则'],
        createdAt: now,
        updatedAt: now,
      ),
    );

    final merged = await service.merge(
      keepId: 'keep',
      mergedIds: ['keep', 'drop'],
    );
    expect(merged, isNotNull);
    expect(merged!.content, '叫你哥哥。改称呼需明确指示。');
    expect(merged.tags.toSet(), {'称呼', '规则'});
    expect(merged.meta['mergedFrom'], ['drop']);
    expect((await dao.get('drop'))!.status, MemoryStatus.archived);
    expect((await dao.get('keep'))!.status, MemoryStatus.active);
  });

  test('editing a memory drops its stale vector', () async {
    final service = buildService(
      _MapEmbedder({
        '称呼哥哥：叫你哥哥': [1, 0],
      }),
    );
    final saved = await service.remember([_candidate('称呼哥哥', '叫你哥哥')]);
    expect(await dao.vectors(), isNotEmpty);
    await service.update(saved.single.id, content: '叫你老弟');
    expect(await dao.vectors(), isEmpty);
  });
}
