// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import '../../core/logger.dart';
import '../../core/platform_info.dart';
import '../../core/text_tools.dart';

/// Owns the single SQLite connection used by the app. The schema is additive
/// and idempotent so an existing OpenNote 2.x database opens in place.
class AppDatabase {
  AppDatabase._(
    this.db,
    this.rootDirectory,
    this._exportsDirectory,
    this._ftsAvailable,
  );

  final Database db;
  final Directory rootDirectory;
  final Directory _exportsDirectory;
  final bool _ftsAvailable;

  /// 6: memories gained embeddings (`memory_vectors`) for semantic dedup.
  static const int schemaVersion = 6;
  static AppDatabase? _instance;

  static AppDatabase get instance {
    final value = _instance;
    if (value == null) {
      throw StateError('AppDatabase has not been opened');
    }
    return value;
  }

  static bool get isOpen => _instance != null;
  bool get ftsAvailable => _ftsAvailable;

  Directory get attachmentsDirectory =>
      Directory(p.join(rootDirectory.path, 'attachments'));
  Directory get skillsDirectory =>
      Directory(p.join(rootDirectory.path, 'skills'));
  Directory get pluginsDirectory =>
      Directory(p.join(rootDirectory.path, 'plugins'));
  Directory get cacheDirectory =>
      Directory(p.join(rootDirectory.path, 'cache'));
  Directory get exportsDirectory => _exportsDirectory;
  Directory get mediaDirectory =>
      Directory(p.join(rootDirectory.path, 'media'));

  static Future<AppDatabase> open({String? overridePath}) async {
    if (_instance != null) return _instance!;

    final root = overridePath != null
        ? Directory(overridePath)
        : await getApplicationSupportDirectory();
    await root.create(recursive: true);

    final databasePath = p.join(root.path, 'opennote.db');
    final platform = PlatformInfo.detect();
    // Mobile exports live in Documents so they are visible in Files (iOS) and
    // can be shared without digging into the private application container.
    final exports = platform.isMobile
        ? Directory(
            p.join(
              (await getApplicationDocumentsDirectory()).path,
              'OpenNoteExports',
            ),
          )
        : Directory(p.join(root.path, 'exports'));
    await exports.create(recursive: true);
    DatabaseFactory factory;
    if (platform.isDesktop) {
      ffi.sqfliteFfiInit();
      factory = ffi.databaseFactoryFfi;
    } else {
      factory = databaseFactory;
    }

    final database = await factory.openDatabase(
      databasePath,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA journal_mode=WAL');
          await db.execute('PRAGMA synchronous=NORMAL');
          await db.execute('PRAGMA foreign_keys=ON');
          await db.execute('PRAGMA busy_timeout=5000');
        },
        onCreate: (db, version) async {
          await _createSchema(db);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          await _migrate(db, oldVersion, newVersion);
        },
        onDowngrade: (db, oldVersion, newVersion) async {
          AppLogger.instance.warn(
            'database',
            'Downgrade detected ($oldVersion -> $newVersion); keeping data',
          );
        },
      ),
    );

    var fts = true;
    try {
      await database.execute('''
        CREATE VIRTUAL TABLE IF NOT EXISTS note_chunks_fts USING fts5(
          chunk_id UNINDEXED,
          note_id UNINDEXED,
          fts_text,
          tokenize='unicode61 remove_diacritics 2'
        )
      ''');
    } catch (error) {
      fts = false;
      AppLogger.instance.warn(
        'database',
        'FTS5 unavailable; falling back to LIKE search',
        error: error,
      );
    }

    await _ensureDirectories(root);
    await database.insert('schema_meta', {
      'key': 'schema_version',
      'value': schemaVersion.toString(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);

    _instance = AppDatabase._(database, root, exports, fts);
    AppLogger.instance.info('database', 'Opened $databasePath (fts=$fts)');
    return _instance!;
  }

  static Future<void> _ensureDirectories(Directory root) async {
    for (final name in [
      'attachments',
      'skills',
      'plugins',
      'cache',
      'exports',
      'media',
    ]) {
      await Directory(p.join(root.path, name)).create(recursive: true);
    }
  }

  Future<void> close() async {
    await db.close();
    if (_instance == this) _instance = null;
  }

  static Future<void> _createSchema(Database db) async {
    final batch = db.batch();

    batch.execute('''
      CREATE TABLE IF NOT EXISTS schema_meta (
        key TEXT PRIMARY KEY,
        value TEXT
      )
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS notes (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        content TEXT DEFAULT '',
        format TEXT DEFAULT 'markdown',
        language TEXT,
        summary TEXT,
        keywords TEXT,
        category TEXT,
        tags TEXT,
        source_url TEXT,
        source_type TEXT DEFAULT 'manual',
        source_title TEXT,
        created_at INTEGER,
        updated_at INTEGER,
        word_count INTEGER DEFAULT 0,
        is_favorite INTEGER DEFAULT 0,
        pinned INTEGER DEFAULT 0,
        archived INTEGER DEFAULT 0,
        is_deleted INTEGER DEFAULT 0,
        deleted_at INTEGER,
        content_hash TEXT,
        meta TEXT
      )
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS categories (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        parentId TEXT,
        level INTEGER DEFAULT 0,
        createdAt INTEGER,
        updatedAt INTEGER,
        isVirtual INTEGER DEFAULT 0,
        icon TEXT,
        color TEXT,
        sortOrder INTEGER DEFAULT 0
      )
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS tags (
        id TEXT PRIMARY KEY,
        name TEXT UNIQUE NOT NULL,
        color TEXT,
        usage_count INTEGER DEFAULT 0
      )
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS attachments (
        id TEXT PRIMARY KEY,
        note_id TEXT NOT NULL,
        kind TEXT NOT NULL,
        path TEXT NOT NULL,
        file_name TEXT,
        mime_type TEXT,
        byte_size INTEGER DEFAULT 0,
        width INTEGER,
        height INTEGER,
        duration_ms INTEGER,
        created_at INTEGER,
        meta TEXT
      )
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS conversations (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        created_at INTEGER,
        updated_at INTEGER,
        archived INTEGER DEFAULT 0,
        mode TEXT DEFAULT 'agent',
        specialist_id TEXT,
        summary TEXT,
        summary_up_to_seq INTEGER DEFAULT 0,
        pinned INTEGER DEFAULT 0,
        meta TEXT
      )
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS messages (
        id TEXT PRIMARY KEY,
        conversation_id TEXT NOT NULL,
        role TEXT NOT NULL,
        content TEXT DEFAULT '',
        thinking TEXT,
        tool_calls TEXT,
        tool_call_id TEXT,
        tool_name TEXT,
        citations TEXT,
        artifacts TEXT,
        status TEXT DEFAULT 'complete',
        seq INTEGER DEFAULT 0,
        created_at INTEGER,
        meta TEXT
      )
    ''');

    // Append-only compaction summary: one row per summarised range, so a new
    // compaction never rewrites the summaries before it.
    batch.execute('''
      CREATE TABLE IF NOT EXISTS conversation_summaries (
        id TEXT PRIMARY KEY,
        conversation_id TEXT NOT NULL,
        seq_start INTEGER DEFAULT 0,
        seq_end INTEGER NOT NULL,
        content TEXT NOT NULL,
        created_at INTEGER
      )
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS memories (
        id TEXT PRIMARY KEY,
        layer TEXT NOT NULL,
        kind TEXT NOT NULL,
        title TEXT NOT NULL,
        content TEXT NOT NULL,
        tags TEXT,
        confidence REAL DEFAULT 0.7,
        importance REAL DEFAULT 0.5,
        access_count INTEGER DEFAULT 0,
        last_accessed_at INTEGER,
        created_at INTEGER,
        updated_at INTEGER,
        expires_at INTEGER,
        source_conversation_id TEXT,
        source_note_id TEXT,
        status TEXT DEFAULT 'active',
        scope TEXT DEFAULT 'global',
        meta TEXT
      )
    ''');

    // One vector per memory, kept out of `memories` so the hot recall query
    // never decodes blobs. Missing rows are backfilled lazily on first dedup.
    batch.execute('''
      CREATE TABLE IF NOT EXISTS memory_vectors (
        memory_id TEXT PRIMARY KEY,
        model TEXT,
        dim INTEGER DEFAULT 0,
        vector BLOB NOT NULL,
        updated_at INTEGER
      )
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS note_chunks (
        id TEXT PRIMARY KEY,
        note_id TEXT NOT NULL,
        ordinal INTEGER DEFAULT 0,
        heading TEXT,
        content TEXT NOT NULL,
        fts_text TEXT,
        token_count INTEGER DEFAULT 0,
        content_hash TEXT,
        embedding BLOB,
        embedding_model TEXT,
        created_at INTEGER
      )
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS tasks (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        detail TEXT,
        due_at INTEGER,
        remind_at INTEGER,
        status TEXT DEFAULT 'open',
        priority TEXT DEFAULT 'normal',
        source TEXT DEFAULT 'manual',
        linked_note_id TEXT,
        external_id TEXT,
        external_provider TEXT,
        recurrence TEXT,
        created_at INTEGER,
        updated_at INTEGER,
        completed_at INTEGER,
        tags TEXT,
        meta TEXT
      )
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS automations (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        description TEXT,
        enabled INTEGER DEFAULT 1,
        trigger TEXT,
        conditions TEXT,
        actions TEXT,
        last_run_at INTEGER,
        next_run_at INTEGER,
        run_count INTEGER DEFAULT 0,
        status TEXT DEFAULT 'idle',
        last_error TEXT,
        notify_mode TEXT DEFAULT 'silent',
        created_at INTEGER,
        updated_at INTEGER,
        meta TEXT
      )
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS automation_runs (
        id TEXT PRIMARY KEY,
        automation_id TEXT NOT NULL,
        started_at INTEGER,
        finished_at INTEGER,
        status TEXT,
        log TEXT,
        error TEXT
      )
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS events (
        id TEXT PRIMARY KEY,
        type TEXT NOT NULL,
        payload TEXT,
        status TEXT DEFAULT 'pending',
        created_at INTEGER,
        processed_at INTEGER
      )
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS skills (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        description TEXT,
        version TEXT,
        source TEXT,
        path TEXT,
        enabled INTEGER DEFAULT 1,
        manifest TEXT,
        installed_at INTEGER,
        updated_at INTEGER
      )
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS plugins (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        version TEXT,
        path TEXT,
        enabled INTEGER DEFAULT 1,
        manifest TEXT,
        installed_at INTEGER,
        updated_at INTEGER,
        error TEXT
      )
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS settings (
        key TEXT PRIMARY KEY,
        value TEXT
      )
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS usage_log (
        id TEXT PRIMARY KEY,
        run_id TEXT,
        provider TEXT,
        model TEXT,
        prompt_tokens INTEGER DEFAULT 0,
        completion_tokens INTEGER DEFAULT 0,
        total_tokens INTEGER DEFAULT 0,
        created_at INTEGER,
        meta TEXT
      )
    ''');

    await batch.commit(noResult: true);

    // A 2.x database may have been opened by SQFLite as "version 0", which
    // triggers onCreate rather than onUpgrade. Patch legacy columns before
    // creating indexes that reference them.
    for (final entry in <String, String>{
      'pinned': 'INTEGER DEFAULT 0',
      'archived': 'INTEGER DEFAULT 0',
      'source_title': 'TEXT',
      'content_hash': 'TEXT',
      'meta': 'TEXT',
    }.entries) {
      await _addColumnIfMissing(db, 'notes', entry.key, entry.value);
    }
    for (final entry in <String, String>{
      'icon': 'TEXT',
      'color': 'TEXT',
      'sortOrder': 'INTEGER DEFAULT 0',
    }.entries) {
      await _addColumnIfMissing(db, 'categories', entry.key, entry.value);
    }

    // 3 -> 4: automations gained a per-schedule notification preference.
    await _addColumnIfMissing(
      db,
      'automations',
      'notify_mode',
      "TEXT DEFAULT 'silent'",
    );

    await _createIndexes(db);
  }

  static Future<void> _createIndexes(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_notes_updated ON notes(is_deleted, updated_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_notes_category ON notes(category, is_deleted, updated_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_notes_favorite ON notes(is_favorite, is_deleted, updated_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_notes_pinned ON notes(pinned, updated_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_messages_conversation ON messages(conversation_id, seq)',
    );
    // Per-conversation usage attributes each run to the newest assistant
    // message before it; without this index that lookup scans the transcript.
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_messages_created ON messages(created_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_conversations_updated ON conversations(updated_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_chunks_note ON note_chunks(note_id, ordinal)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_memories_layer ON memories(layer, status, updated_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_tasks_due ON tasks(status, due_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_automations_next ON automations(enabled, next_run_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_events_created ON events(created_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_attachments_note ON attachments(note_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_conv_summaries '
      'ON conversation_summaries(conversation_id, seq_end)',
    );
  }

  static Future<void> _migrate(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    AppLogger.instance.info(
      'database',
      'Migrating schema $oldVersion -> $newVersion',
    );

    // OpenNote 2.x created tables without a version. Always run the additive
    // schema first, then patch legacy columns.
    await _createSchema(db);

    const noteColumns = <String, String>{
      'pinned': 'INTEGER DEFAULT 0',
      'archived': 'INTEGER DEFAULT 0',
      'source_title': 'TEXT',
      'content_hash': 'TEXT',
      'meta': 'TEXT',
    };
    for (final entry in noteColumns.entries) {
      await _addColumnIfMissing(db, 'notes', entry.key, entry.value);
    }

    for (final entry in <String, String>{
      'icon': 'TEXT',
      'color': 'TEXT',
      'sortOrder': 'INTEGER DEFAULT 0',
    }.entries) {
      await _addColumnIfMissing(db, 'categories', entry.key, entry.value);
    }

    // 3 -> 4: automations gained a per-schedule notification preference.
    await _addColumnIfMissing(
      db,
      'automations',
      'notify_mode',
      "TEXT DEFAULT 'silent'",
    );

    // 4 -> 5: the rolling summary became an append-only list of segments.
    // Wrap whatever text a 4.x conversation already carried into one segment.
    await db.execute('''
      INSERT INTO conversation_summaries
        (id, conversation_id, seq_start, seq_end, content, created_at)
      SELECT lower(hex(randomblob(16))), c.id, 0, c.summary_up_to_seq, c.summary,
             strftime('%s','now') * 1000
      FROM conversations c
      WHERE c.summary IS NOT NULL AND trim(c.summary) <> ''
        AND c.summary_up_to_seq > 0
        AND NOT EXISTS (
          SELECT 1 FROM conversation_summaries s WHERE s.conversation_id = c.id
        )
    ''');

    await _migrateLegacyMemories(db);
    await _migrateLegacyChats(db);
    await _backfillNoteHashes(db);
    await _createIndexes(db);

    await db.insert('schema_meta', {
      'key': 'schema_version',
      'value': newVersion.toString(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> _addColumnIfMissing(
    Database db,
    String table,
    String column,
    String definition,
  ) async {
    final columns = await db.rawQuery('PRAGMA table_info($table)');
    final names = columns.map((c) => c['name']?.toString()).toSet();
    if (!names.contains(column)) {
      await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
    }
  }

  static Future<void> _migrateLegacyMemories(Database db) async {
    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name='agent_memories'",
    );
    if (tables.isEmpty) return;

    final existing = await db.rawQuery('SELECT COUNT(*) AS c FROM memories');
    final count = (existing.first['c'] as num?)?.toInt() ?? 0;
    if (count > 0) return;

    final rows = await db.query('agent_memories');
    for (final row in rows) {
      final legacyType = (row['type'] ?? 'fact').toString();
      final layer = legacyType == 'experience' ? 'procedural' : 'semantic';
      final kind = legacyType == 'profile'
          ? 'profile'
          : legacyType == 'experience'
          ? 'lesson'
          : 'fact';
      await db.insert('memories', {
        'id': row['id'],
        'layer': layer,
        'kind': kind,
        'title': row['key'] ?? '记忆',
        'content': row['value'] ?? '',
        'tags': row['tags'],
        'confidence': ((row['confidence'] as num?)?.toDouble() ?? 1) / 5,
        'importance': 0.6,
        'access_count': row['frequency'] ?? 1,
        'last_accessed_at': row['last_accessed'] is String
            ? DateTime.tryParse(
                row['last_accessed'] as String,
              )?.millisecondsSinceEpoch
            : row['last_accessed'],
        'created_at': row['created_at'] is String
            ? DateTime.tryParse(
                row['created_at'] as String,
              )?.millisecondsSinceEpoch
            : row['created_at'],
        'updated_at': DateTime.now().millisecondsSinceEpoch,
        'status': (row['is_expired'] as num?) == 1 ? 'expired' : 'active',
        'scope': 'global',
        'meta': '{"migratedFrom":"agent_memories"}',
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  static Future<void> _migrateLegacyChats(Database db) async {
    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name='chat_messages'",
    );
    if (tables.isEmpty) return;
    final existing = await db.rawQuery('SELECT COUNT(*) AS c FROM messages');
    if (((existing.first['c'] as num?)?.toInt() ?? 0) > 0) return;
    final marker = await db.query(
      'config',
      where: 'key = ?',
      whereArgs: ['chat_messages_migrated_v3'],
      limit: 1,
    );
    if (marker.isNotEmpty) return;
    final rows = await db.query('chat_messages', orderBy: 'timestamp ASC');
    if (rows.isEmpty) {
      await db.insert('config', {
        'key': 'chat_messages_migrated_v3',
        'value': 'true',
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      return;
    }
    const conversationId = 'legacy-v2-conversation';
    var first = DateTime.now().millisecondsSinceEpoch;
    var last = first;
    for (final row in rows) {
      final stamp = DateTime.tryParse((row['timestamp'] ?? '').toString());
      final millis = stamp?.millisecondsSinceEpoch ?? first;
      if (millis < first) first = millis;
      if (millis > last) last = millis;
    }
    await db.insert('conversations', {
      'id': conversationId,
      'title': '历史对话（2.x 迁移）',
      'created_at': first,
      'updated_at': last,
      'archived': 0,
      'mode': 'agent',
      'summary': null,
      'summary_up_to_seq': 0,
      'pinned': 0,
      'meta': '{"migratedFrom":"chat_messages"}',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    var seq = 0;
    for (final row in rows) {
      seq++;
      final messageType = (row['messageType'] ?? 'assistant').toString();
      final roleValue = (row['role'] ?? 'assistant').toString();
      final role = switch (messageType) {
        'system' => 'system',
        'toolExecution' => 'system',
        _ => roleValue == 'user' ? 'user' : 'assistant',
      };
      final content = (row['content'] ?? '').toString();
      final toolCalls = row['tool_calls']?.toString();
      final stamp = DateTime.tryParse((row['timestamp'] ?? '').toString());
      await db.insert('messages', {
        'id': (row['id'] ?? 'legacy-$seq').toString(),
        'conversation_id': conversationId,
        'role': role,
        'content': messageType == 'toolExecution'
            ? '[工具执行记录]\n$content'
            : content,
        'thinking': row['thinking'],
        'tool_calls': toolCalls,
        'tool_call_id': null,
        'tool_name': null,
        'citations': null,
        'artifacts': null,
        'status': (row['isError'] as num?) == 1 ? 'error' : 'complete',
        'seq': seq,
        'created_at': stamp?.millisecondsSinceEpoch ?? first,
        'meta': '{"migratedFrom":"chat_messages"}',
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    await db.insert('config', {
      'key': 'chat_messages_migrated_v3',
      'value': 'true',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> _backfillNoteHashes(Database db) async {
    final rows = await db.query(
      'notes',
      columns: ['id', 'content'],
      where: 'content_hash IS NULL',
      limit: 500,
    );
    for (final row in rows) {
      final content = (row['content'] ?? '').toString();
      final hash = TextTools.sha256Hex(content);
      await db.update(
        'notes',
        {'content_hash': hash},
        where: 'id = ?',
        whereArgs: [row['id']],
      );
    }
  }
}
