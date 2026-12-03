// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../core/json.dart';
import '../../core/text_tools.dart';
import '../../domain/category.dart';
import '../../domain/note.dart';
import 'app_database.dart';

class NoteDao {
  NoteDao(this._app);

  final AppDatabase _app;
  final Uuid _uuid = const Uuid();

  Database get _db => _app.db;

  Future<void> upsert(Note note) async {
    final now = DateTime.now();
    final hash = TextTools.sha256Hex(note.content);
    final value = note.copyWith(
      updatedAt: note.updatedAt ?? now,
      createdAt: note.createdAt ?? now,
      contentHash: hash,
      wordCount: _wordCount(note.content),
    );
    await _db.insert(
      'notes',
      value.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await _syncTags(value.tags);
  }

  Future<void> updateFields(String id, Map<String, Object?> fields) async {
    final patch = Map<String, Object?>.from(fields)
      ..['updated_at'] = DateTime.now().millisecondsSinceEpoch;
    if (patch.containsKey('content')) {
      patch['content_hash'] = TextTools.sha256Hex(patch['content'].toString());
      patch['word_count'] = _wordCount(patch['content'].toString());
    }
    await _db.update('notes', patch, where: 'id = ?', whereArgs: [id]);
  }

  Future<Note?> get(String id, {bool includeDeleted = false}) async {
    final rows = await _db.query(
      'notes',
      where: includeDeleted ? 'id = ?' : 'id = ? AND is_deleted = 0',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Note.fromMap(rows.first);
  }

  Future<Note?> getByTitle(String title) async {
    final rows = await _db.query(
      'notes',
      where: 'is_deleted = 0 AND title = ?',
      whereArgs: [title],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Note.fromMap(rows.first);
  }

  Future<List<NoteSummary>> list({
    String? categoryId,
    List<String>? categoryIds,
    String? tag,
    bool favoritesOnly = false,
    bool deletedOnly = false,
    bool includeArchived = false,
    String? query,
    int limit = 200,
    int offset = 0,
  }) async {
    final where = <String>[];
    final args = <Object?>[];

    where.add(deletedOnly ? 'n.is_deleted = 1' : 'n.is_deleted = 0');
    if (!includeArchived && !deletedOnly) {
      where.add('(n.archived IS NULL OR n.archived = 0)');
    }
    if (categoryIds != null && categoryIds.isNotEmpty) {
      final placeholders = List.filled(categoryIds.length, '?').join(',');
      where.add('n.category IN ($placeholders)');
      args.addAll(categoryIds);
    } else if (categoryId != null) {
      where.add('n.category = ?');
      args.add(categoryId);
    }
    if (tag != null && tag.isNotEmpty) {
      where.add("n.tags LIKE ?");
      args.add('%"$tag"%');
    }
    if (favoritesOnly) where.add('n.is_favorite = 1');

    if (query != null && query.trim().isNotEmpty) {
      final terms = TextTools.topicTerms(query);
      // A query made only of function words still gets a literal search.
      final effective = terms.isEmpty
          ? TextTools.searchTerms(query).take(6).toList()
          : terms;
      if (terms.isNotEmpty) {
        final clauses = <String>[];
        for (final term in effective) {
          clauses.add(
            '(n.title LIKE ? OR n.content LIKE ? OR n.summary LIKE ?)',
          );
          final like = '%$term%';
          args
            ..add(like)
            ..add(like)
            ..add(like);
        }
        where.add('(${clauses.join(' OR ')})');
      }
    }

    final rows = await _db.rawQuery(
      '''
      SELECT n.*,
        (SELECT COUNT(*) FROM attachments a WHERE a.note_id = n.id) AS attachment_count
      FROM notes n
      WHERE ${where.join(' AND ')}
      ORDER BY n.pinned DESC, n.updated_at DESC
      LIMIT ? OFFSET ?
      ''',
      [...args, limit, offset],
    );
    return rows.map(_summaryFromRow).toList();
  }

  Future<int> count({
    String? categoryId,
    bool favoritesOnly = false,
    bool deletedOnly = false,
  }) async {
    final where = <String>[deletedOnly ? 'is_deleted = 1' : 'is_deleted = 0'];
    final args = <Object?>[];
    if (categoryId != null) {
      where.add('category = ?');
      args.add(categoryId);
    }
    if (favoritesOnly) where.add('is_favorite = 1');
    final result = await _db.rawQuery(
      'SELECT COUNT(*) AS c FROM notes WHERE ${where.join(' AND ')}',
      args,
    );
    return (result.first['c'] as num?)?.toInt() ?? 0;
  }

  Future<void> softDelete(String id) async {
    await _db.update(
      'notes',
      {'is_deleted': 1, 'deleted_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> restore(String id) async {
    await _db.update(
      'notes',
      {'is_deleted': 0, 'deleted_at': null},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> hardDelete(String id) async {
    await _db.delete('notes', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> emptyTrash() async {
    await _db.delete('notes', where: 'is_deleted = 1');
  }

  Future<void> setFavorite(String id, bool value) async {
    await _db.update(
      'notes',
      {'is_favorite': value ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> setPinned(String id, bool value) async {
    await _db.update(
      'notes',
      {'pinned': value ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> setCategory(String id, String? categoryId) async {
    await _db.update(
      'notes',
      {'category': categoryId},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  String _marks(int count) => List.filled(count, '?').join(',');

  Future<void> setFavoriteMany(Iterable<String> ids, bool value) async {
    final values = ids.toList(growable: false);
    if (values.isEmpty) return;
    await _db.update(
      'notes',
      {'is_favorite': value ? 1 : 0},
      where: 'id IN (${_marks(values.length)})',
      whereArgs: values,
    );
  }

  Future<void> setPinnedMany(Iterable<String> ids, bool value) async {
    final values = ids.toList(growable: false);
    if (values.isEmpty) return;
    await _db.update(
      'notes',
      {'pinned': value ? 1 : 0},
      where: 'id IN (${_marks(values.length)})',
      whereArgs: values,
    );
  }

  Future<void> softDeleteMany(Iterable<String> ids) async {
    final values = ids.toList(growable: false);
    if (values.isEmpty) return;
    await _db.update(
      'notes',
      {'is_deleted': 1, 'deleted_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id IN (${_marks(values.length)})',
      whereArgs: values,
    );
  }

  Future<void> restoreMany(Iterable<String> ids) async {
    final values = ids.toList(growable: false);
    if (values.isEmpty) return;
    await _db.update(
      'notes',
      {'is_deleted': 0, 'deleted_at': null},
      where: 'id IN (${_marks(values.length)})',
      whereArgs: values,
    );
  }

  Future<void> hardDeleteMany(Iterable<String> ids) async {
    final values = ids.toList(growable: false);
    if (values.isEmpty) return;
    await _db.delete(
      'notes',
      where: 'id IN (${_marks(values.length)})',
      whereArgs: values,
    );
  }

  Future<void> setCategoryMany(Iterable<String> ids, String? categoryId) async {
    final values = ids.toList(growable: false);
    if (values.isEmpty) return;
    await _db.update(
      'notes',
      {'category': categoryId},
      where: 'id IN (${_marks(values.length)})',
      whereArgs: values,
    );
  }

  Future<List<Note>> allForIndexing({int limit = 10000}) async {
    final rows = await _db.query(
      'notes',
      where: 'is_deleted = 0',
      orderBy: 'updated_at DESC',
      limit: limit,
    );
    return rows.map(Note.fromMap).toList();
  }

  Future<List<Note>> notesByIds(Iterable<String> ids) async {
    final values = ids.toList();
    if (values.isEmpty) return [];
    final placeholders = List.filled(values.length, '?').join(',');
    final rows = await _db.query(
      'notes',
      where: 'id IN ($placeholders)',
      whereArgs: values,
    );
    return rows.map(Note.fromMap).toList();
  }

  // ---------------- categories ----------------

  Future<List<NoteCategory>> categories() async {
    final rows = await _db.rawQuery('''
      SELECT c.*, (SELECT COUNT(*) FROM notes n
        WHERE n.category = c.id AND n.is_deleted = 0) AS note_count
      FROM categories c
      ORDER BY c.level ASC, c.sortOrder ASC, c.name ASC
    ''');
    return rows.map((row) {
      final category = NoteCategory.fromMap(row);
      return category.copyWith(noteCount: Json.asInt(row['note_count']) ?? 0);
    }).toList();
  }

  Future<String> createCategory(String name, {String? parentId}) async {
    var parentLevel = 0;
    if (parentId != null) {
      final parentRows = await _db.query(
        'categories',
        columns: ['level'],
        where: 'id = ?',
        whereArgs: [parentId],
      );
      if (parentRows.isNotEmpty) {
        parentLevel = Json.asInt(parentRows.first['level']) ?? 0;
      }
    }
    final id = _uuid.v4();
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.insert('categories', {
      'id': id,
      'name': name,
      'parentId': parentId,
      'level': parentId == null ? 0 : parentLevel + 1,
      'createdAt': now,
      'updatedAt': now,
      'isVirtual': 0,
      'sortOrder': 0,
    });
    return id;
  }

  Future<void> renameCategory(String id, String name) async {
    await _db.update(
      'categories',
      {'name': name, 'updatedAt': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteCategory(String id) async {
    await deleteCategoryTree(id, strategy: CategoryDeleteStrategy.releaseNotes);
  }

  Future<int> countNotesInCategories(Iterable<String> ids) async {
    final values = ids.toList();
    if (values.isEmpty) return 0;
    final placeholders = List.filled(values.length, '?').join(',');
    final result = await _db.rawQuery(
      'SELECT COUNT(*) AS c FROM notes WHERE is_deleted = 0 '
      'AND category IN ($placeholders)',
      values,
    );
    return (result.first['c'] as num?)?.toInt() ?? 0;
  }

  /// Deletes a category and all of its descendants.
  ///
  /// [strategy] controls what happens to notes in the subtree. Returns the ids
  /// of notes that were touched so the caller can update the search index.
  Future<List<String>> deleteCategoryTree(
    String id, {
    required CategoryDeleteStrategy strategy,
  }) async {
    return _db.transaction<List<String>>((txn) async {
      final rows = await txn.query('categories', columns: ['id', 'parentId']);
      final children = <String, List<String>>{};
      for (final row in rows) {
        final parent = row['parentId'] as String?;
        if (parent == null) continue;
        children.putIfAbsent(parent, () => []).add(row['id'] as String);
      }
      final ids = <String>[];
      void collect(String current) {
        if (ids.contains(current)) return;
        ids.add(current);
        for (final child in children[current] ?? const <String>[]) {
          collect(child);
        }
      }

      collect(id);
      if (ids.isEmpty) return const <String>[];
      final placeholders = List.filled(ids.length, '?').join(',');
      final noteRows = await txn.query(
        'notes',
        columns: ['id'],
        where: 'category IN ($placeholders)',
        whereArgs: ids,
      );
      final noteIds = noteRows
          .map((row) => row['id'] as String)
          .toList(growable: false);

      if (strategy == CategoryDeleteStrategy.releaseNotes) {
        await txn.update(
          'notes',
          {'category': null},
          where: 'category IN ($placeholders)',
          whereArgs: ids,
        );
      } else if (noteIds.isNotEmpty) {
        await txn.update(
          'notes',
          {'category': null},
          where: 'category IN ($placeholders)',
          whereArgs: ids,
        );
        await txn.update(
          'notes',
          {
            'is_deleted': 1,
            'deleted_at': DateTime.now().millisecondsSinceEpoch,
          },
          where: 'id IN (${List.filled(noteIds.length, '?').join(',')})',
          whereArgs: noteIds,
        );
      }
      await txn.delete(
        'categories',
        where: 'id IN ($placeholders)',
        whereArgs: ids,
      );
      return noteIds;
    });
  }

  // ---------------- tags ----------------

  Future<List<NoteTag>> tags() async {
    final rows = await _db.rawQuery('''
      SELECT t.*, (
        SELECT COUNT(*) FROM notes n
        WHERE n.is_deleted = 0 AND n.tags LIKE '%"' || t.name || '"%'
      ) AS counted
      FROM tags t
    ''');
    final tags = rows.map((row) {
      final tag = NoteTag.fromMap(row);
      return NoteTag(
        id: tag.id,
        name: tag.name,
        color: tag.color,
        usageCount: Json.asInt(row['counted']) ?? tag.usageCount,
      );
    }).toList();
    tags.sort((a, b) => b.usageCount.compareTo(a.usageCount));
    return tags;
  }

  Future<void> _syncTags(List<String> tags) async {
    for (final tag in tags) {
      final name = tag.trim();
      if (name.isEmpty) continue;
      final existing = await _db.query(
        'tags',
        columns: ['id'],
        where: 'name = ?',
        whereArgs: [name],
        limit: 1,
      );
      if (existing.isEmpty) {
        await _db.insert('tags', {
          'id': _uuid.v4(),
          'name': name,
          'color': null,
          'usage_count': 1,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    }
  }

  Future<void> recomputeTagUsage() async {
    final tags = await _db.query('tags');
    for (final tag in tags) {
      final name = tag['name']?.toString() ?? '';
      if (name.isEmpty) continue;
      final result = await _db.rawQuery(
        'SELECT COUNT(*) AS c FROM notes WHERE is_deleted = 0 AND tags LIKE ?',
        ['%"$name"%'],
      );
      await _db.update(
        'tags',
        {'usage_count': (result.first['c'] as num?)?.toInt() ?? 0},
        where: 'id = ?',
        whereArgs: [tag['id']],
      );
    }
  }

  NoteSummary _summaryFromRow(Map<String, Object?> row) {
    final content = (row['content'] ?? '').toString();
    final previewSource = (row['summary'] ?? '').toString().trim().isNotEmpty
        ? (row['summary'] ?? '').toString()
        : content;
    return NoteSummary(
      id: (row['id'] ?? '').toString(),
      title: (row['title'] ?? '').toString(),
      preview: TextTools.truncate(
        _plain(content.isEmpty ? previewSource : content),
        180,
      ),
      summary: row['summary'] as String?,
      categoryId: row['category'] as String?,
      tags: Json.decodeList(row['tags'] as String?).cast<String>(),
      updatedAt: _date(row['updated_at']),
      createdAt: _date(row['created_at']),
      isFavorite: Json.asInt(row['is_favorite']) == 1,
      isPinned: Json.asInt(row['pinned']) == 1,
      isDeleted: Json.asInt(row['is_deleted']) == 1,
      format: NoteFormat.values.firstWhere(
        (f) => f.name == row['format'],
        orElse: () => NoteFormat.markdown,
      ),
      wordCount: Json.asInt(row['word_count']) ?? 0,
      attachmentCount: Json.asInt(row['attachment_count']) ?? 0,
    );
  }

  static String _plain(String content) {
    var text = content
        .replaceAll(RegExp(r'```[\s\S]*?```'), ' ')
        .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), ' ')
        .replaceAll(RegExp(r'\[([^\]]*)\]\([^)]*\)'), r'$1')
        .replaceAll(RegExp(r'[#>*_~`]'), ' ');
    return TextTools.normalizeWhitespace(text);
  }

  static DateTime? _date(Object? value) {
    final millis = Json.asInt(value);
    return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
  }

  static int _wordCount(String content) {
    final text = TextTools.normalizeWhitespace(content);
    if (text.isEmpty) return 0;
    final cjk = TextTools.cjkCount(text);
    final latin = text
        .replaceAll(RegExp(r'[\u4E00-\u9FFF]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .length;
    return cjk + latin;
  }
}
