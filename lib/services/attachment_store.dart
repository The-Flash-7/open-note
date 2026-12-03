// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../core/logger.dart';
import '../data/database/app_database.dart';
import '../data/database/attachment_dao.dart';
import '../domain/attachment.dart';

class AttachmentStore {
  AttachmentStore({required this.db, required this.dao});

  final AppDatabase db;
  final AttachmentDao dao;
  final Uuid _uuid = const Uuid();

  Future<Attachment> saveBytes({
    required String noteId,
    required Uint8List bytes,
    required String fileName,
    String? mimeType,
    AttachmentKind? kind,
  }) async {
    final safeName = _sanitize(fileName);
    final id = _uuid.v4();
    final directory = Directory(p.join(db.attachmentsDirectory.path, noteId));
    await directory.create(recursive: true);
    final file = File(p.join(directory.path, '${id}_$safeName'));
    await file.writeAsBytes(bytes, flush: true);

    final attachment = Attachment(
      id: id,
      noteId: noteId,
      kind: kind ?? _kindFor(safeName, mimeType),
      path: file.path,
      fileName: safeName,
      mimeType: mimeType,
      byteSize: bytes.length,
      createdAt: DateTime.now(),
    );
    await dao.upsert(attachment);
    return attachment;
  }

  Future<Attachment> saveFile({
    required String noteId,
    required String sourcePath,
    String? fileName,
    String? mimeType,
    AttachmentKind? kind,
  }) async {
    // Copy instead of readAsBytes: a one-hour recording is >100 MB and the
    // previous implementation held the whole file in memory.
    final safeName = _sanitize(fileName ?? p.basename(sourcePath));
    final id = _uuid.v4();
    final directory = Directory(p.join(db.attachmentsDirectory.path, noteId));
    await directory.create(recursive: true);
    final file = File(p.join(directory.path, '${id}_$safeName'));
    await File(sourcePath).copy(file.path);
    final byteSize = await file.length();
    final attachment = Attachment(
      id: id,
      noteId: noteId,
      kind: kind ?? _kindFor(safeName, mimeType),
      path: file.path,
      fileName: safeName,
      mimeType: mimeType,
      byteSize: byteSize,
      createdAt: DateTime.now(),
    );
    await dao.upsert(attachment);
    return attachment;
  }

  Future<Attachment> saveNetworkImage({
    required String noteId,
    required Uint8List bytes,
    required String url,
  }) async {
    final ext = _extensionFromUrl(url) ?? 'png';
    return saveBytes(
      noteId: noteId,
      bytes: bytes,
      fileName: 'image_${_shortHash(url)}.$ext',
      mimeType: 'image/$ext',
      kind: AttachmentKind.image,
    );
  }

  Future<File?> resolve(String reference) async {
    if (reference.isEmpty) return null;
    if (reference.startsWith('attachment://')) {
      final id = reference.substring('attachment://'.length);
      final attachment = await dao.get(id);
      if (attachment == null) return null;
      final file = File(attachment.path);
      return file.existsSync() ? file : null;
    }
    if (reference.startsWith('file://')) {
      final path = Uri.parse(reference).toFilePath();
      final file = File(path);
      return file.existsSync() ? file : null;
    }
    final file = File(reference);
    if (file.existsSync()) return file;
    return null;
  }

  String markdownReference(Attachment attachment) =>
      'attachment://${attachment.id}';

  Future<void> deleteForNote(String noteId) async {
    final directory = Directory(p.join(db.attachmentsDirectory.path, noteId));
    try {
      if (directory.existsSync()) await directory.delete(recursive: true);
    } catch (error) {
      AppLogger.instance.warn(
        'attachments',
        'Failed to delete $noteId',
        error: error,
      );
    }
    await dao.deleteForNote(noteId);
  }

  Future<void> delete(Attachment attachment) async {
    try {
      final file = File(attachment.path);
      if (file.existsSync()) await file.delete();
    } catch (_) {}
    await dao.delete(attachment.id);
  }

  static String _sanitize(String name) {
    final base = p
        .basename(name)
        .replaceAll(RegExp(r'[^\w.\-\u4e00-\u9fff]'), '_');
    if (base.length <= 80) return base;
    final ext = p.extension(base);
    return '${base.substring(0, 80 - ext.length)}$ext';
  }

  static AttachmentKind _kindFor(String name, String? mime) {
    final ext = p.extension(name).toLowerCase();
    if (mime?.startsWith('image/') == true ||
        {
          '.png',
          '.jpg',
          '.jpeg',
          '.gif',
          '.webp',
          '.svg',
          '.bmp',
        }.contains(ext)) {
      return AttachmentKind.image;
    }
    if (mime?.startsWith('audio/') == true ||
        {'.mp3', '.wav', '.m4a', '.aac', '.flac', '.ogg'}.contains(ext)) {
      return AttachmentKind.audio;
    }
    if (mime?.startsWith('video/') == true ||
        {'.mp4', '.mov', '.mkv', '.webm', '.avi'}.contains(ext)) {
      return AttachmentKind.video;
    }
    return AttachmentKind.file;
  }

  static String? _extensionFromUrl(String url) {
    final path = Uri.tryParse(url)?.path ?? '';
    final ext = p.extension(path).replaceFirst('.', '').toLowerCase();
    if (ext.isEmpty || ext.length > 5) return null;
    return ext == 'jpeg' ? 'jpg' : ext;
  }

  static String _shortHash(String value) =>
      crypto.sha1.convert(value.codeUnits).toString().substring(0, 10);
}
