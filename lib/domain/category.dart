// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../core/json.dart';

class NoteCategory {
  const NoteCategory({
    required this.id,
    required this.name,
    this.parentId,
    this.level = 0,
    this.createdAt,
    this.updatedAt,
    this.isVirtual = false,
    this.icon,
    this.color,
    this.sortOrder = 0,
    this.noteCount = 0,
  });

  final String id;
  final String name;
  final String? parentId;
  final int level;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final bool isVirtual;
  final String? icon;
  final String? color;
  final int sortOrder;
  final int noteCount;

  NoteCategory copyWith({
    String? name,
    Object? parentId = _unset,
    int? level,
    bool? isVirtual,
    Object? icon = _unset,
    Object? color = _unset,
    int? sortOrder,
    int? noteCount,
    DateTime? updatedAt,
  }) {
    return NoteCategory(
      id: id,
      name: name ?? this.name,
      parentId: parentId == _unset ? this.parentId : parentId as String?,
      level: level ?? this.level,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      isVirtual: isVirtual ?? this.isVirtual,
      icon: icon == _unset ? this.icon : icon as String?,
      color: color == _unset ? this.color : color as String?,
      sortOrder: sortOrder ?? this.sortOrder,
      noteCount: noteCount ?? this.noteCount,
    );
  }

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'parentId': parentId,
    'level': level,
    'createdAt': createdAt?.millisecondsSinceEpoch,
    'updatedAt': updatedAt?.millisecondsSinceEpoch,
    'isVirtual': isVirtual ? 1 : 0,
    'icon': icon,
    'color': color,
    'sortOrder': sortOrder,
  };

  factory NoteCategory.fromMap(Map<String, Object?> map) => NoteCategory(
    id: (map['id'] ?? '').toString(),
    name: (map['name'] ?? '').toString(),
    parentId: map['parentId'] as String?,
    level: Json.asInt(map['level']) ?? 0,
    createdAt: _date(map['createdAt']),
    updatedAt: _date(map['updatedAt']),
    isVirtual: Json.asInt(map['isVirtual']) == 1,
    icon: map['icon'] as String?,
    color: map['color'] as String?,
    sortOrder: Json.asInt(map['sortOrder']) ?? 0,
  );

  static DateTime? _date(Object? value) {
    final millis = Json.asInt(value);
    return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
  }
}

class NoteTag {
  const NoteTag({
    required this.id,
    required this.name,
    this.color,
    this.usageCount = 0,
  });

  final String id;
  final String name;
  final String? color;
  final int usageCount;

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'color': color,
    'usage_count': usageCount,
  };

  factory NoteTag.fromMap(Map<String, Object?> map) => NoteTag(
    id: (map['id'] ?? '').toString(),
    name: (map['name'] ?? '').toString(),
    color: map['color'] as String?,
    usageCount: Json.asInt(map['usage_count']) ?? 0,
  );
}

const _unset = Object();

/// What happens to notes when a category (and its descendants) is deleted.
enum CategoryDeleteStrategy {
  /// Keep the notes and move them to "Uncategorized".
  releaseNotes,

  /// Move the notes to the trash together with the categories. They remain
  /// recoverable from the trash.
  trashNotes,
}

/// Aggregated data shown in the delete-category confirmation dialog.
class CategoryDeletionImpact {
  const CategoryDeletionImpact({
    required this.category,
    required this.subtree,
    required this.noteCount,
  });

  final NoteCategory category;
  final List<NoteCategory> subtree;

  /// Number of non-deleted notes in [subtree], including child categories.
  final int noteCount;

  int get childCount => subtree.length - 1;
  bool get hasNotes => noteCount > 0;
  bool get hasChildren => childCount > 0;

  List<String> get categoryIds => subtree.map((item) => item.id).toList();
}
