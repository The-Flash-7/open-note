// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import '../agent/rag/indexer.dart';
import '../core/event_bus.dart';
import '../core/text_tools.dart';
import '../data/database/attachment_dao.dart';
import '../data/database/note_dao.dart';
import '../domain/category.dart';
import '../domain/note.dart';
import 'attachment_store.dart';

class NoteService {
  NoteService({
    required this.notes,
    required this.attachments,
    required this.attachmentStore,
    required this.indexer,
    required this.events,
  });

  final NoteDao notes;
  final AttachmentDao attachments;
  final AttachmentStore attachmentStore;
  final NoteIndexer indexer;
  final EventBus events;
  final Uuid _uuid = const Uuid();

  Future<Note> create({
    String? title,
    required String content,
    NoteFormat format = NoteFormat.markdown,
    String? categoryId,
    List<String> tags = const [],
    String? sourceUrl,
    NoteSourceType sourceType = NoteSourceType.manual,
    String? sourceTitle,
    String? id,
    bool index = true,
  }) async {
    final now = DateTime.now();
    final note = Note(
      id: id ?? _uuid.v4(),
      title: (title == null || title.trim().isEmpty)
          ? titleFromContent(content)
          : title.trim(),
      content: content,
      format: format,
      summary: null,
      keywords: const [],
      categoryId: categoryId,
      tags: tags,
      sourceUrl: sourceUrl,
      sourceType: sourceType,
      sourceTitle: sourceTitle,
      createdAt: now,
      updatedAt: now,
      contentHash: TextTools.sha256Hex(content),
    );
    await notes.upsert(note);
    if (index) await indexer.indexNote(note);
    events.publish(
      DomainEvent(
        type: 'note.created',
        payload: {
          'noteId': note.id,
          'title': note.title,
          'sourceType': note.sourceType.name,
        },
      ),
    );
    return note;
  }

  Future<Note> update(Note note, {bool index = true}) async {
    final updated = note.copyWith(updatedAt: DateTime.now());
    await notes.upsert(updated);
    if (index) await indexer.indexNote(updated);
    events.publish(
      DomainEvent(
        type: 'note.updated',
        payload: {'noteId': updated.id, 'title': updated.title},
      ),
    );
    return updated;
  }

  Future<Note?> updateContent(String id, String content) async {
    final note = await notes.get(id);
    if (note == null) return null;
    return update(note.copyWith(content: content));
  }

  Future<Note?> append(String id, String extra) async {
    final note = await notes.get(id);
    if (note == null) return null;
    final content = note.content.trimRight().isEmpty
        ? extra
        : '${note.content.trimRight()}\n\n$extra';
    return update(note.copyWith(content: content));
  }

  Future<void> softDelete(String id) async {
    await notes.softDelete(id);
    await indexer.removeNote(id);
    events.publish(DomainEvent(type: 'note.deleted', payload: {'noteId': id}));
    events.publish(
      DomainEvent(
        type: 'category.changed',
        payload: {'action': 'note-deleted', 'noteId': id},
      ),
    );
  }

  Future<void> restore(String id) async {
    await notes.restore(id);
    final note = await notes.get(id);
    if (note != null) await indexer.indexNote(note);
    events.publish(DomainEvent(type: 'note.restored', payload: {'noteId': id}));
    events.publish(
      DomainEvent(
        type: 'category.changed',
        payload: {'action': 'note-restored', 'noteId': id},
      ),
    );
  }

  Future<void> hardDelete(String id) async {
    await attachmentStore.deleteForNote(id);
    await indexer.removeNote(id);
    await notes.hardDelete(id);
    events.publish(DomainEvent(type: 'note.purged', payload: {'noteId': id}));
    events.publish(
      DomainEvent(
        type: 'category.changed',
        payload: {'action': 'note-purged', 'noteId': id},
      ),
    );
  }

  Future<void> emptyTrash() async {
    final trash = await notes.list(deletedOnly: true, limit: 10000);
    for (final item in trash) {
      await hardDelete(item.id);
    }
  }

  Future<void> setFavoriteMany(
    Iterable<String> ids, {
    required bool favorite,
  }) async {
    final values = ids.toList(growable: false);
    if (values.isEmpty) return;
    await notes.setFavoriteMany(values, favorite);
    for (final id in values) {
      events.publish(
        DomainEvent(
          type: 'note.updated',
          payload: {'noteId': id, 'favorite': favorite},
        ),
      );
    }
  }

  Future<void> setPinnedMany(
    Iterable<String> ids, {
    required bool pinned,
  }) async {
    final values = ids.toList(growable: false);
    if (values.isEmpty) return;
    await notes.setPinnedMany(values, pinned);
    for (final id in values) {
      events.publish(
        DomainEvent(
          type: 'note.updated',
          payload: {'noteId': id, 'pinned': pinned},
        ),
      );
    }
  }

  Future<void> softDeleteMany(Iterable<String> ids) async {
    final values = ids.toList(growable: false);
    if (values.isEmpty) return;
    await notes.softDeleteMany(values);
    for (final id in values) {
      await indexer.removeNote(id);
      events.publish(
        DomainEvent(type: 'note.deleted', payload: {'noteId': id}),
      );
    }
    events.publish(
      DomainEvent(
        type: 'category.changed',
        payload: {'action': 'notes-deleted', 'count': values.length},
      ),
    );
  }

  Future<void> restoreMany(Iterable<String> ids) async {
    final values = ids.toList(growable: false);
    if (values.isEmpty) return;
    final restored = await notes.notesByIds(values);
    await notes.restoreMany(values);
    for (final note in restored) {
      await indexer.indexNote(note);
      events.publish(
        DomainEvent(type: 'note.restored', payload: {'noteId': note.id}),
      );
    }
    events.publish(
      DomainEvent(
        type: 'category.changed',
        payload: {'action': 'notes-restored', 'count': values.length},
      ),
    );
  }

  Future<void> hardDeleteMany(Iterable<String> ids) async {
    final values = ids.toList(growable: false);
    if (values.isEmpty) return;
    for (final id in values) {
      await attachmentStore.deleteForNote(id);
      await indexer.removeNote(id);
    }
    await notes.hardDeleteMany(values);
    for (final id in values) {
      events.publish(DomainEvent(type: 'note.purged', payload: {'noteId': id}));
    }
    events.publish(
      DomainEvent(
        type: 'category.changed',
        payload: {'action': 'notes-purged', 'count': values.length},
      ),
    );
  }

  Future<void> setCategoryMany(Iterable<String> ids, String? categoryId) async {
    final values = ids.toList(growable: false);
    if (values.isEmpty) return;
    await notes.setCategoryMany(values, categoryId);
    for (final id in values) {
      events.publish(
        DomainEvent(type: 'note.updated', payload: {'noteId': id}),
      );
    }
    events.publish(
      DomainEvent(
        type: 'category.changed',
        payload: {'action': 'notes-moved', 'categoryId': categoryId},
      ),
    );
  }

  Future<void> toggleFavorite(String id) async {
    final note = await notes.get(id);
    if (note == null) return;
    await notes.setFavorite(id, !note.isFavorite);
    events.publish(
      DomainEvent(
        type: 'note.updated',
        payload: {'noteId': id, 'favorite': !note.isFavorite},
      ),
    );
  }

  Future<void> togglePinned(String id) async {
    final note = await notes.get(id);
    if (note == null) return;
    await notes.setPinned(id, !note.isPinned);
  }

  Future<Note?> insertImage({
    required String noteId,
    required List<int> bytes,
    required String fileName,
  }) async {
    final note = await notes.get(noteId);
    if (note == null) return null;
    final attachment = await attachmentStore.saveBytes(
      noteId: noteId,
      bytes: bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
      fileName: fileName,
      mimeType: _mimeFor(fileName),
    );
    final snippet =
        '![${_altFrom(fileName)}](${attachmentStore.markdownReference(attachment)})';
    final content = note.content.trimRight().isEmpty
        ? snippet
        : '${note.content.trimRight()}\n\n$snippet\n';
    return update(note.copyWith(content: content));
  }

  // ---------------- categories ----------------

  Future<List<NoteCategory>> categories() async {
    final all = await notes.categories();
    return all.where((category) => !category.isVirtual).toList();
  }

  /// Returns [id] plus every descendant category id in depth-first order.
  Future<List<String>> categorySubtreeIds(String id) async {
    final all = await categories();
    final children = <String, List<NoteCategory>>{};
    for (final category in all) {
      final parent = category.parentId;
      if (parent == null) continue;
      children.putIfAbsent(parent, () => []).add(category);
    }
    final ids = <String>[];
    void collect(String current) {
      if (ids.contains(current)) return;
      ids.add(current);
      for (final child in children[current] ?? const <NoteCategory>[]) {
        collect(child.id);
      }
    }

    collect(id);
    return ids;
  }

  Future<NoteCategory?> resolveCategory({String? id, String? name}) async {
    final all = await categories();
    if (id != null && id.trim().isNotEmpty) {
      for (final category in all) {
        if (category.id == id) return category;
      }
      return null;
    }
    final target = name?.trim();
    if (target == null || target.isEmpty) return null;
    final byPath = all.where(
      (category) =>
          categoryPath(category, all).toLowerCase() == target.toLowerCase(),
    );
    if (byPath.length == 1) return byPath.first;
    final byName = all.where(
      (category) => category.name.toLowerCase() == target.toLowerCase(),
    );
    return byName.length == 1 ? byName.first : null;
  }

  String categoryPath(NoteCategory category, List<NoteCategory> all) {
    final names = <String>[category.name];
    var parentId = category.parentId;
    var guard = 0;
    while (parentId != null && guard++ < 32) {
      NoteCategory? parent;
      for (final item in all) {
        if (item.id == parentId) {
          parent = item;
          break;
        }
      }
      if (parent == null) break;
      names.insert(0, parent.name);
      parentId = parent.parentId;
    }
    return names.join(' / ');
  }

  Future<NoteCategory> createCategory(String name, {String? parentId}) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('分类名称不能为空');
    }
    final all = await categories();
    if (parentId != null && !all.any((item) => item.id == parentId)) {
      throw StateError('父分类不存在');
    }
    final duplicated = all.any(
      (item) =>
          (item.parentId ?? '') == (parentId ?? '') &&
          item.name.toLowerCase() == trimmed.toLowerCase(),
    );
    if (duplicated) {
      throw StateError('同一级下已存在分类「$trimmed」');
    }
    final id = await notes.createCategory(trimmed, parentId: parentId);
    events.publish(
      DomainEvent(
        type: 'category.changed',
        payload: {'action': 'created', 'categoryId': id},
      ),
    );
    return (await categories()).firstWhere((item) => item.id == id);
  }

  Future<void> renameCategory(String id, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('分类名称不能为空');
    }
    final all = await categories();
    final current = all.where((item) => item.id == id).firstOrNull;
    if (current == null) throw StateError('分类不存在');
    final duplicated = all.any(
      (item) =>
          item.id != id &&
          (item.parentId ?? '') == (current.parentId ?? '') &&
          item.name.toLowerCase() == trimmed.toLowerCase(),
    );
    if (duplicated) {
      throw StateError('同一级下已存在分类「$trimmed」');
    }
    await notes.renameCategory(id, trimmed);
    events.publish(
      DomainEvent(
        type: 'category.changed',
        payload: {'action': 'renamed', 'categoryId': id},
      ),
    );
  }

  Future<CategoryDeletionImpact> categoryDeletionImpact(String id) async {
    final all = await categories();
    final root = all.where((item) => item.id == id).firstOrNull;
    if (root == null) throw StateError('分类不存在');
    final children = <String, List<NoteCategory>>{};
    for (final category in all) {
      final parent = category.parentId;
      if (parent == null) continue;
      children.putIfAbsent(parent, () => []).add(category);
    }
    final subtree = <NoteCategory>[];
    void collect(NoteCategory current) {
      if (subtree.any((item) => item.id == current.id)) return;
      subtree.add(current);
      for (final child in children[current.id] ?? const <NoteCategory>[]) {
        collect(child);
      }
    }

    collect(root);
    final count = await notes.countNotesInCategories(
      subtree.map((item) => item.id),
    );
    return CategoryDeletionImpact(
      category: root,
      subtree: subtree,
      noteCount: count,
    );
  }

  Future<CategoryDeletionImpact> deleteCategory(
    String id, {
    required CategoryDeleteStrategy strategy,
  }) async {
    final impact = await categoryDeletionImpact(id);
    final affected = await notes.deleteCategoryTree(id, strategy: strategy);
    if (strategy == CategoryDeleteStrategy.trashNotes) {
      for (final noteId in affected) {
        await indexer.removeNote(noteId);
        events.publish(
          DomainEvent(type: 'note.deleted', payload: {'noteId': noteId}),
        );
      }
    } else {
      for (final noteId in affected) {
        events.publish(
          DomainEvent(type: 'note.updated', payload: {'noteId': noteId}),
        );
      }
    }
    events.publish(
      DomainEvent(
        type: 'category.changed',
        payload: {
          'action': 'deleted',
          'categoryId': id,
          'noteCount': impact.noteCount,
          'strategy': strategy.name,
        },
      ),
    );
    return impact;
  }

  Future<Note?> setCategory(String noteId, String? categoryId) async {
    final note = await notes.get(noteId);
    if (note == null) return null;
    final updated = await update(note.copyWith(categoryId: categoryId));
    events.publish(
      DomainEvent(
        type: 'category.changed',
        payload: {
          'action': 'note-moved',
          'noteId': noteId,
          'categoryId': categoryId,
        },
      ),
    );
    return updated;
  }

  Future<List<Note>> findByIds(Iterable<String> ids) => notes.notesByIds(ids);

  String titleFromContent(String content) {
    final plain = TextTools.normalizeWhitespace(
      content
          .replaceAll(RegExp(r'```[\s\S]*?```'), ' ')
          .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), ' ')
          .replaceAll(RegExp(r'\[([^\]]*)\]\([^)]*\)'), r'$1')
          .replaceAll(RegExp(r'[#>*_~`]'), ' '),
    );
    if (plain.isEmpty) return '未命名笔记';
    final firstLine = plain.split(RegExp(r'[。！？.!?\n]')).first.trim();
    return TextTools.truncate(
      firstLine.isEmpty ? plain : firstLine,
      48,
      ellipsis: '…',
    );
  }

  static String _mimeFor(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.svg')) return 'image/svg+xml';
    return 'image/png';
  }

  static String _altFrom(String fileName) {
    final dot = fileName.lastIndexOf('.');
    return dot > 0 ? fileName.substring(0, dot) : fileName;
  }
}
