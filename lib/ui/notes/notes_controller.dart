// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../../app/app_services.dart';
import '../../core/logger.dart';
import '../../domain/category.dart';
import '../../domain/note.dart';

enum NoteFilter { all, favorites, trash }

class NotesController extends ChangeNotifier {
  NotesController(this.services) {
    _bindEvents();
  }

  final AppServices services;

  List<NoteSummary> _items = [];
  List<NoteCategory> _categories = [];
  int _totalNotes = 0;
  Note? _selected;
  NoteFilter _filter = NoteFilter.all;
  String _query = '';
  String? _categoryId;
  List<String>? _categoryIds;
  String? _tag;
  bool _loading = false;
  String? _error;
  DateTime _lastLocalWrite = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _searchDebounce;
  Timer? _saveDebounce;
  Timer? _eventDebounce;
  bool _dirty = false;

  List<NoteSummary> get items => _items;
  List<NoteCategory> get categories => _categories;

  /// Every note that is not in the trash, independent of the current filter or
  /// search. The 问答 header says "27 篇" even while the list shows one tag.
  int get totalNotes => _totalNotes;
  Note? get selected => _selected;
  NoteFilter get filter => _filter;
  String get query => _query;
  String? get categoryId => _categoryId;
  String? get tag => _tag;
  NoteCategory? get selectedCategory {
    for (final category in _categories) {
      if (category.id == _categoryId) return category;
    }
    return null;
  }

  /// Direct and descendant note counts for a category. Category rows store the
  /// direct count; menus should show the aggregate so a parent with notes only
  /// in child categories does not look empty.
  int categoryTotalNotes(NoteCategory category) {
    final ids = <String>{category.id};
    var changed = true;
    while (changed) {
      changed = false;
      for (final item in _categories) {
        final parent = item.parentId;
        if (parent != null && ids.contains(parent) && ids.add(item.id)) {
          changed = true;
        }
      }
    }
    var total = 0;
    for (final item in _categories) {
      if (ids.contains(item.id)) total += item.noteCount;
    }
    return total;
  }

  /// Categories in depth-first order, suitable for indented menus.
  List<NoteCategory> get orderedCategories {
    final children = <String?, List<NoteCategory>>{};
    for (final category in _categories) {
      children.putIfAbsent(category.parentId, () => []).add(category);
    }
    final result = <NoteCategory>[];
    void walk(String? parent) {
      for (final category in children[parent] ?? const <NoteCategory>[]) {
        result.add(category);
        walk(category.id);
      }
    }

    walk(null);
    for (final category in _categories) {
      if (!result.any((item) => item.id == category.id)) result.add(category);
    }
    return result;
  }

  bool get loading => _loading;
  String? get error => _error;
  bool get dirty => _dirty;
  bool get isEmpty => !_loading && _items.isEmpty;

  void _bindEvents() {
    for (final type in [
      'note.created',
      'note.updated',
      'note.deleted',
      'note.restored',
      'note.purged',
    ]) {
      services.events.on(type, (_) => _scheduleEventRefresh());
    }
    services.events.on('category.changed', (_) => _scheduleCategoryRefresh());
  }

  Future<void> init() async {
    await refreshCategories();
    await refresh();
    // Restore the note that was open last time, but do not auto-open the first
    // result. Opening with a blank reading pane is intentional: the user can
    // collapse a note for privacy and that choice should survive a restart.
    _selected = null;
    final last = services.settings.settings.lastNoteId;
    if (last != null && _items.any((item) => item.id == last)) {
      await select(last);
    }
  }

  Future<void> refresh() async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      _items = await services.notes.list(
        query: _query,
        favoritesOnly: _filter == NoteFilter.favorites,
        deletedOnly: _filter == NoteFilter.trash,
        categoryId: _categoryId,
        categoryIds: _categoryIds,
        tag: _tag,
        limit: 500,
      );
      _totalNotes = await services.notes.count();
      if (_selected != null &&
          !_items.any((item) => item.id == _selected!.id)) {
        // Keep the open note if it was merely filtered out; only drop it when
        // it was deleted or no longer matches a hard filter.
        if (_filter == NoteFilter.trash || _query.isNotEmpty) {
          _selected = null;
        }
      }
    } catch (error, stack) {
      _error = '$error';
      AppLogger.instance.warn(
        'notes',
        'Refresh failed',
        error: error,
        stackTrace: stack,
      );
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> select(String id) async {
    await flush();
    final note = await services.notes.get(id, includeDeleted: true);
    _selected = note;
    notifyListeners();
  }

  /// Collapse the reading pane. Unsaved edits are flushed first so clicking
  /// the active card again never loses content.
  Future<void> deselect() async {
    await flush();
    if (_selected == null) return;
    _selected = null;
    notifyListeners();
  }

  /// Id of the note created by the most recent "new note" action. The editor
  /// uses it to open straight into writing, because a fresh note exists to be
  /// typed into while existing notes open in reading mode.
  String? _lastCreatedId;
  String? get lastCreatedId => _lastCreatedId;

  /// Consumes the marker so re-opening the same note later uses the saved
  /// layout instead of forcing write mode again.
  void consumeCreated(String id) {
    if (_lastCreatedId == id) _lastCreatedId = null;
  }

  Future<Note?> create() async {
    final note = await services.noteService.create(
      content: '',
      format: services.settings.settings.defaultNoteFormat,
      index: false,
    );
    _filter = NoteFilter.all;
    _query = '';
    _lastCreatedId = note.id;
    await refresh();
    await select(note.id);
    return note;
  }

  void updateDraft({String? title, String? content}) {
    final current = _selected;
    if (current == null) return;
    _selected = current.copyWith(
      title: title,
      content: content,
      updatedAt: DateTime.now(),
    );
    _dirty = true;
    notifyListeners();
    _scheduleSave();
  }

  void _scheduleSave() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 650), flush);
  }

  Future<void> flush() async {
    _saveDebounce?.cancel();
    final note = _selected;
    if (note == null || !_dirty) return;
    _dirty = false;
    _lastLocalWrite = DateTime.now();
    try {
      final saved = await services.noteService.update(note);
      _selected = saved;
      final index = _items.indexWhere((item) => item.id == saved.id);
      if (index >= 0) {
        _items[index] = NoteSummary.fromNote(saved);
        _items.sort((a, b) {
          if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
          return (b.updatedAt ?? DateTime(0)).compareTo(
            a.updatedAt ?? DateTime(0),
          );
        });
      }
      notifyListeners();
    } catch (error, stack) {
      _error = '$error';
      _dirty = true;
      notifyListeners();
      AppLogger.instance.warn(
        'notes',
        'Save failed',
        error: error,
        stackTrace: stack,
      );
    }
  }

  Future<void> setTitle(String title) async {
    updateDraft(title: title);
  }

  Future<void> toggleFavorite(String id) async {
    await services.noteService.toggleFavorite(id);
    await refresh();
    if (_selected?.id == id) await select(id);
  }

  Future<void> togglePinned(String id) async {
    await services.noteService.togglePinned(id);
    await refresh();
    if (_selected?.id == id) await select(id);
  }

  Future<void> delete(String id) async {
    await flush();
    await services.noteService.softDelete(id);
    final wasSelected = _selected?.id == id;
    await refreshCategories();
    await refresh();
    if (wasSelected) {
      // Show the empty reading pane rather than silently opening another
      // note, which may contain private content.
      _selected = null;
      notifyListeners();
    }
  }

  Future<void> restore(String id) async {
    await services.noteService.restore(id);
    await refreshCategories();
    await refresh();
  }

  Future<void> setFavoriteMany(Iterable<String> ids, bool value) async {
    await services.noteService.setFavoriteMany(ids, favorite: value);
    await refresh();
  }

  Future<void> setPinnedMany(Iterable<String> ids, bool value) async {
    await services.noteService.setPinnedMany(ids, pinned: value);
    await refresh();
  }

  Future<void> deleteMany(Iterable<String> ids) async {
    await flush();
    final values = ids.toSet();
    await services.noteService.softDeleteMany(values);
    if (values.contains(_selected?.id)) _selected = null;
    await refreshCategories();
    await refresh();
    notifyListeners();
  }

  Future<void> restoreMany(Iterable<String> ids) async {
    await services.noteService.restoreMany(ids);
    await refreshCategories();
    await refresh();
  }

  Future<void> hardDeleteMany(Iterable<String> ids) async {
    final values = ids.toSet();
    await services.noteService.hardDeleteMany(values);
    if (values.contains(_selected?.id)) _selected = null;
    await refreshCategories();
    await refresh();
    notifyListeners();
  }

  Future<void> moveManyToCategory(
    Iterable<String> ids,
    String? categoryId,
  ) async {
    await flush();
    await services.noteService.setCategoryMany(ids, categoryId);
    await refreshCategories();
    await refresh();
  }

  Future<void> emptyTrash() async {
    await services.noteService.emptyTrash();
    _selected = null;
    await refreshCategories();
    await refresh();
  }

  Future<void> setCategory(String? categoryId) async {
    final note = _selected;
    if (note == null) return;
    _selected = note.copyWith(categoryId: categoryId);
    _dirty = true;
    await flush();
    // Category note counts are denormalised in the category list cache. Without
    // this refresh the filter menu and the open manager keep showing 0 after a
    // note is moved.
    await refreshCategories();
    await refresh();
  }

  Future<void> setFormat(NoteFormat format) async {
    final note = _selected;
    if (note == null) return;
    _selected = note.copyWith(format: format);
    _dirty = true;
    await flush();
  }

  Future<void> addTag(String tag) async {
    final note = _selected;
    if (note == null || tag.trim().isEmpty) return;
    final tags = {...note.tags, tag.trim()}.toList();
    _selected = note.copyWith(tags: tags);
    _dirty = true;
    await flush();
    await refresh();
  }

  Future<void> removeTag(String tag) async {
    final note = _selected;
    if (note == null) return;
    _selected = note.copyWith(tags: note.tags.where((t) => t != tag).toList());
    _dirty = true;
    await flush();
    await refresh();
  }

  Future<Note?> insertImage(Uint8List bytes, String fileName) async {
    final note = _selected;
    if (note == null) return null;
    await flush();
    final updated = await services.noteService.insertImage(
      noteId: note.id,
      bytes: bytes,
      fileName: fileName,
    );
    if (updated != null) {
      _selected = updated;
      notifyListeners();
    }
    return updated;
  }

  void setQuery(String value) {
    _query = value;
    notifyListeners();
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 260), refresh);
  }

  void setFilter(NoteFilter value) {
    _filter = value;
    if (value == NoteFilter.trash) {
      _categoryId = null;
      _categoryIds = null;
    }
    _selected = null;
    refresh();
  }

  Future<void> setCategoryFilter(String? value) async {
    _categoryId = value;
    if (value == null) {
      _categoryIds = null;
    } else {
      // Browsing a category starts from the normal note list rather than
      // combining with a previous trash/favorites filter.
      _filter = NoteFilter.all;
      _categoryIds = await services.noteService.categorySubtreeIds(value);
    }
    await refresh();
  }

  Future<void> refreshCategories() async {
    try {
      _categories = await services.noteService.categories();
      if (_categoryId != null &&
          !_categories.any((item) => item.id == _categoryId)) {
        _categoryId = null;
        _categoryIds = null;
      }
      notifyListeners();
    } catch (error, stack) {
      AppLogger.instance.warn(
        'notes',
        'Category refresh failed',
        error: error,
        stackTrace: stack,
      );
    }
  }

  Future<NoteCategory> createCategory(String name, {String? parentId}) async {
    final category = await services.noteService.createCategory(
      name,
      parentId: parentId,
    );
    await refreshCategories();
    return category;
  }

  Future<void> renameCategory(String id, String name) async {
    await services.noteService.renameCategory(id, name);
    await refreshCategories();
  }

  Future<CategoryDeletionImpact> categoryImpact(String id) =>
      services.noteService.categoryDeletionImpact(id);

  Future<CategoryDeletionImpact> deleteCategory(
    String id, {
    required CategoryDeleteStrategy strategy,
  }) async {
    final impact = await services.noteService.deleteCategory(
      id,
      strategy: strategy,
    );
    await refreshCategories();
    await refresh();
    final selectedId = _selected?.id;
    if (selectedId != null) {
      final latest = await services.notes.get(selectedId, includeDeleted: true);
      _selected = latest == null || latest.isDeleted ? null : latest;
      notifyListeners();
    }
    return impact;
  }

  void _scheduleCategoryRefresh() {
    _eventDebounce?.cancel();
    _eventDebounce = Timer(const Duration(milliseconds: 250), () async {
      await refreshCategories();
    });
  }

  void setTagFilter(String? value) {
    _tag = value;
    refresh();
  }

  void _scheduleEventRefresh() {
    if (DateTime.now().difference(_lastLocalWrite).inMilliseconds < 900) {
      return;
    }
    _eventDebounce?.cancel();
    _eventDebounce = Timer(const Duration(milliseconds: 350), () async {
      await refresh();
      if (_selected != null) {
        final note = await services.notes.get(
          _selected!.id,
          includeDeleted: true,
        );
        if (note != null) {
          _selected = note;
          notifyListeners();
        }
      }
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _saveDebounce?.cancel();
    _eventDebounce?.cancel();
    super.dispose();
  }
}
