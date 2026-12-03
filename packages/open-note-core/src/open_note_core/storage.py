# Copyright (c) 2026 litongshuai
# SPDX-License-Identifier: MIT OR Apache-2.0
"""SQLite storage for OpenNote 3.x.

The Flutter app owns migrations; this module is defensive and idempotent so CLI
and MCP can open an existing database safely and create a compatible one when
the app has not run yet.
"""
from __future__ import annotations

import hashlib
import json
import re
import sqlite3
import threading
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional

from .paths import default_db_path

SCHEMA_VERSION = 3


def _now_ms() -> int:
    return int(datetime.now(tz=timezone.utc).timestamp() * 1000)


def _json(value: Optional[str], fallback):
    if not value:
        return fallback
    try:
        return json.loads(value)
    except Exception:
        return fallback


def _bigrams(text: str) -> str:
    out: List[str] = []
    run: List[str] = []

    def flush():
        if not run:
            return
        value = "".join(run)
        if len(value) == 1:
            out.append(value)
        else:
            out.extend(value[i:i + 2] for i in range(len(value) - 1))
        run.clear()

    for char in text:
        if "\u4e00" <= char <= "\u9fff":
            run.append(char)
        else:
            flush()
            if re.match(r"[A-Za-z0-9_]", char):
                out.append(char.lower())
            else:
                out.append(" ")
    flush()
    return " ".join(item for item in out if item and item != " ")


class OpenNoteStore:
    def __init__(self, db_path: Optional[str | Path] = None, readonly: bool = False):
        self.db_path = Path(db_path) if db_path else default_db_path()
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._lock = threading.RLock()
        if readonly:
            uri = f"file:{self.db_path}?mode=ro"
            self.conn = sqlite3.connect(uri, uri=True, check_same_thread=False)
        else:
            self.conn = sqlite3.connect(str(self.db_path), check_same_thread=False)
        self.conn.row_factory = sqlite3.Row
        self.conn.execute("PRAGMA busy_timeout=5000")
        if not readonly:
            self.conn.execute("PRAGMA journal_mode=WAL")
            self._ensure_schema()

    # ------------------------------------------------------------------ schema
    def _ensure_schema(self) -> None:
        with self._lock, self.conn:
            self.conn.executescript(
                """
                CREATE TABLE IF NOT EXISTS schema_meta (key TEXT PRIMARY KEY, value TEXT);
                CREATE TABLE IF NOT EXISTS notes (
                    id TEXT PRIMARY KEY, title TEXT NOT NULL, content TEXT DEFAULT '',
                    format TEXT DEFAULT 'markdown', language TEXT, summary TEXT, keywords TEXT,
                    category TEXT, tags TEXT, source_url TEXT, source_type TEXT DEFAULT 'manual',
                    source_title TEXT, created_at INTEGER, updated_at INTEGER, word_count INTEGER DEFAULT 0,
                    is_favorite INTEGER DEFAULT 0, pinned INTEGER DEFAULT 0, archived INTEGER DEFAULT 0,
                    is_deleted INTEGER DEFAULT 0, deleted_at INTEGER, content_hash TEXT, meta TEXT
                );
                CREATE TABLE IF NOT EXISTS categories (
                    id TEXT PRIMARY KEY, name TEXT NOT NULL, parentId TEXT, level INTEGER DEFAULT 0,
                    createdAt INTEGER, updatedAt INTEGER, isVirtual INTEGER DEFAULT 0,
                    icon TEXT, color TEXT, sortOrder INTEGER DEFAULT 0
                );
                CREATE TABLE IF NOT EXISTS tags (
                    id TEXT PRIMARY KEY, name TEXT UNIQUE NOT NULL, color TEXT, usage_count INTEGER DEFAULT 0
                );
                CREATE TABLE IF NOT EXISTS attachments (
                    id TEXT PRIMARY KEY, note_id TEXT NOT NULL, kind TEXT NOT NULL, path TEXT NOT NULL,
                    file_name TEXT, mime_type TEXT, byte_size INTEGER DEFAULT 0, width INTEGER, height INTEGER,
                    duration_ms INTEGER, created_at INTEGER, meta TEXT
                );
                CREATE TABLE IF NOT EXISTS conversations (
                    id TEXT PRIMARY KEY, title TEXT NOT NULL, created_at INTEGER, updated_at INTEGER,
                    archived INTEGER DEFAULT 0, mode TEXT DEFAULT 'agent', specialist_id TEXT,
                    summary TEXT, summary_up_to_seq INTEGER DEFAULT 0, pinned INTEGER DEFAULT 0, meta TEXT
                );
                CREATE TABLE IF NOT EXISTS messages (
                    id TEXT PRIMARY KEY, conversation_id TEXT NOT NULL, role TEXT NOT NULL,
                    content TEXT DEFAULT '', thinking TEXT, tool_calls TEXT, tool_call_id TEXT,
                    tool_name TEXT, citations TEXT, artifacts TEXT, status TEXT DEFAULT 'complete',
                    seq INTEGER DEFAULT 0, created_at INTEGER, meta TEXT
                );
                CREATE TABLE IF NOT EXISTS memories (
                    id TEXT PRIMARY KEY, layer TEXT NOT NULL, kind TEXT NOT NULL, title TEXT NOT NULL,
                    content TEXT NOT NULL, tags TEXT, confidence REAL DEFAULT 0.7, importance REAL DEFAULT 0.5,
                    access_count INTEGER DEFAULT 0, last_accessed_at INTEGER, created_at INTEGER,
                    updated_at INTEGER, expires_at INTEGER, source_conversation_id TEXT,
                    source_note_id TEXT, status TEXT DEFAULT 'active', scope TEXT DEFAULT 'global', meta TEXT
                );
                CREATE TABLE IF NOT EXISTS note_chunks (
                    id TEXT PRIMARY KEY, note_id TEXT NOT NULL, ordinal INTEGER DEFAULT 0, heading TEXT,
                    content TEXT NOT NULL, fts_text TEXT, token_count INTEGER DEFAULT 0,
                    content_hash TEXT, embedding BLOB, embedding_model TEXT, created_at INTEGER
                );
                CREATE TABLE IF NOT EXISTS tasks (
                    id TEXT PRIMARY KEY, title TEXT NOT NULL, detail TEXT, due_at INTEGER, remind_at INTEGER,
                    status TEXT DEFAULT 'open', priority TEXT DEFAULT 'normal', source TEXT DEFAULT 'manual',
                    linked_note_id TEXT, external_id TEXT, external_provider TEXT, recurrence TEXT,
                    created_at INTEGER, updated_at INTEGER, completed_at INTEGER, tags TEXT, meta TEXT
                );
                CREATE TABLE IF NOT EXISTS automations (
                    id TEXT PRIMARY KEY, name TEXT NOT NULL, description TEXT, enabled INTEGER DEFAULT 1,
                    trigger TEXT, conditions TEXT, actions TEXT, last_run_at INTEGER, next_run_at INTEGER,
                    run_count INTEGER DEFAULT 0, status TEXT DEFAULT 'idle', last_error TEXT,
                    created_at INTEGER, updated_at INTEGER, meta TEXT
                );
                CREATE TABLE IF NOT EXISTS automation_runs (
                    id TEXT PRIMARY KEY, automation_id TEXT NOT NULL, started_at INTEGER, finished_at INTEGER,
                    status TEXT, log TEXT, error TEXT
                );
                CREATE TABLE IF NOT EXISTS events (
                    id TEXT PRIMARY KEY, type TEXT NOT NULL, payload TEXT, status TEXT DEFAULT 'pending',
                    created_at INTEGER, processed_at INTEGER
                );
                CREATE TABLE IF NOT EXISTS skills (
                    id TEXT PRIMARY KEY, name TEXT NOT NULL, description TEXT, version TEXT, source TEXT,
                    path TEXT, enabled INTEGER DEFAULT 1, manifest TEXT, installed_at INTEGER, updated_at INTEGER
                );
                CREATE TABLE IF NOT EXISTS plugins (
                    id TEXT PRIMARY KEY, name TEXT NOT NULL, version TEXT, path TEXT, enabled INTEGER DEFAULT 1,
                    manifest TEXT, installed_at INTEGER, updated_at INTEGER, error TEXT
                );
                CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT);
                CREATE TABLE IF NOT EXISTS usage_log (
                    id TEXT PRIMARY KEY, run_id TEXT, provider TEXT, model TEXT,
                    prompt_tokens INTEGER DEFAULT 0, completion_tokens INTEGER DEFAULT 0,
                    total_tokens INTEGER DEFAULT 0, created_at INTEGER, meta TEXT
                );
                CREATE INDEX IF NOT EXISTS idx_notes_updated ON notes(is_deleted, updated_at DESC);
                CREATE INDEX IF NOT EXISTS idx_notes_category ON notes(category, is_deleted, updated_at DESC);
                CREATE INDEX IF NOT EXISTS idx_tasks_due ON tasks(status, due_at);
                CREATE INDEX IF NOT EXISTS idx_memories_layer ON memories(layer, status, updated_at DESC);
                INSERT OR REPLACE INTO schema_meta(key, value) VALUES ('schema_version', '3');
                """
            )
            # Legacy 2.x columns.
            self._add_column("notes", "pinned", "INTEGER DEFAULT 0")
            self._add_column("notes", "archived", "INTEGER DEFAULT 0")
            self._add_column("notes", "source_title", "TEXT")
            self._add_column("notes", "content_hash", "TEXT")
            self._add_column("notes", "meta", "TEXT")
            try:
                self.conn.execute(
                    "CREATE VIRTUAL TABLE IF NOT EXISTS note_chunks_fts USING fts5("
                    "chunk_id UNINDEXED, note_id UNINDEXED, fts_text, tokenize='unicode61')"
                )
            except sqlite3.OperationalError:
                pass

    def _add_column(self, table: str, column: str, definition: str) -> None:
        columns = {row[1] for row in self.conn.execute(f"PRAGMA table_info({table})")}
        if column not in columns:
            self.conn.execute(f"ALTER TABLE {table} ADD COLUMN {column} {definition}")

    # ------------------------------------------------------------------ notes
    def get_note(self, note_id: str, include_deleted: bool = False) -> Optional[Dict[str, Any]]:
        query = "SELECT * FROM notes WHERE id = ?"
        if not include_deleted:
            query += " AND is_deleted = 0"
        with self._lock:
            row = self.conn.execute(query, (note_id,)).fetchone()
        return self._note(row) if row else None

    def list_notes(
        self,
        limit: int = 20,
        offset: int = 0,
        category: Optional[str] = None,
        favorite: bool = False,
        deleted: bool = False,
        tag: Optional[str] = None,
    ) -> List[Dict[str, Any]]:
        where = ["is_deleted = ?"]
        args: List[Any] = [1 if deleted else 0]
        if category:
            where.append("category = ?")
            args.append(category)
        if favorite:
            where.append("is_favorite = 1")
        if tag:
            where.append("tags LIKE ?")
            args.append(f'%"{tag}"%')
        query = (
            "SELECT * FROM notes WHERE "
            + " AND ".join(where)
            + " ORDER BY pinned DESC, updated_at DESC LIMIT ? OFFSET ?"
        )
        args.extend([max(1, min(limit, 500)), max(0, offset)])
        with self._lock:
            rows = self.conn.execute(query, args).fetchall()
        return [self._note(row) for row in rows]

    def search_notes(self, query: str, limit: int = 20) -> List[Dict[str, Any]]:
        query = query.strip()
        if not query:
            return []
        results: Dict[str, Dict[str, Any]] = {}
        with self._lock:
            like = f"%{query}%"
            rows = self.conn.execute(
                "SELECT * FROM notes WHERE is_deleted = 0 AND "
                "(title LIKE ? OR content LIKE ? OR summary LIKE ?) "
                "ORDER BY updated_at DESC LIMIT ?",
                (like, like, like, limit),
            ).fetchall()
            for row in rows:
                note = self._note(row)
                note["snippet"] = self._snippet(note.get("content", ""), query)
                results[note["id"]] = note
            # FTS chunk search for semantic-ish matches (CJK bigrams).
            terms = [item for item in _bigrams(query).split() if len(item) >= 2][:12]
            if terms:
                fts = " OR ".join(f'"{term}"' for term in terms)
                try:
                    chunk_rows = self.conn.execute(
                        "SELECT c.note_id, c.content AS chunk_content FROM note_chunks_fts f "
                        "JOIN note_chunks c ON c.id = f.chunk_id "
                        "WHERE note_chunks_fts MATCH ? LIMIT ?",
                        (fts, limit * 3),
                    ).fetchall()
                    for row in chunk_rows:
                        note_id = row["note_id"]
                        if note_id in results:
                            continue
                        note_row = self.conn.execute(
                            "SELECT * FROM notes WHERE id = ? AND is_deleted = 0", (note_id,)
                        ).fetchone()
                        if note_row:
                            note = self._note(note_row)
                            note["snippet"] = (row["chunk_content"] or "")[:220]
                            results[note_id] = note
                        if len(results) >= limit:
                            break
                except sqlite3.OperationalError:
                    pass
        return list(results.values())[:limit]

    def create_note(
        self,
        title: str,
        content: str = "",
        format: str = "markdown",
        category: Optional[str] = None,
        tags: Optional[Iterable[str]] = None,
        source_url: Optional[str] = None,
        source_type: str = "cli",
    ) -> Dict[str, Any]:
        note_id = str(uuid.uuid4())
        now = _now_ms()
        tags_list = [str(tag).strip() for tag in (tags or []) if str(tag).strip()]
        with self._lock, self.conn:
            self.conn.execute(
                "INSERT INTO notes(id, title, content, format, category, tags, source_url, source_type, "
                "created_at, updated_at, word_count, content_hash) VALUES (?,?,?,?,?,?,?,?,?,?,?,?)",
                (
                    note_id,
                    title.strip() or "未命名笔记",
                    content,
                    format,
                    category,
                    json.dumps(tags_list, ensure_ascii=False),
                    source_url,
                    source_type,
                    now,
                    now,
                    len(content.split()),
                    hashlib.sha256(content.encode("utf-8")).hexdigest(),
                ),
            )
            self._sync_tags(tags_list)
        note = self.get_note(note_id)
        assert note is not None
        self._index_note(note)
        return note

    def update_note(
        self,
        note_id: str,
        title: Optional[str] = None,
        content: Optional[str] = None,
        category: Optional[str] = None,
        tags: Optional[Iterable[str]] = None,
        favorite: Optional[bool] = None,
    ) -> Optional[Dict[str, Any]]:
        note = self.get_note(note_id)
        if not note:
            return None
        fields = ["updated_at = ?"]
        args: List[Any] = [_now_ms()]
        if title is not None:
            fields.append("title = ?")
            args.append(title)
        if content is not None:
            fields.append("content = ?")
            args.append(content)
            fields.append("content_hash = ?")
            args.append(hashlib.sha256(content.encode("utf-8")).hexdigest())
            fields.append("word_count = ?")
            args.append(len(content.split()))
        if category is not None:
            fields.append("category = ?")
            args.append(category)
        if tags is not None:
            fields.append("tags = ?")
            args.append(json.dumps([tag for tag in tags], ensure_ascii=False))
        if favorite is not None:
            fields.append("is_favorite = ?")
            args.append(1 if favorite else 0)
        args.append(note_id)
        with self._lock, self.conn:
            self.conn.execute(f"UPDATE notes SET {', '.join(fields)} WHERE id = ?", args)
        updated = self.get_note(note_id)
        if updated and content is not None:
            self._index_note(updated)
        return updated

    def delete_note(self, note_id: str, hard: bool = False) -> bool:
        if not self.get_note(note_id, include_deleted=True):
            return False
        with self._lock, self.conn:
            if hard:
                self.conn.execute("DELETE FROM notes WHERE id = ?", (note_id,))
                self.conn.execute("DELETE FROM note_chunks WHERE note_id = ?", (note_id,))
                try:
                    self.conn.execute("DELETE FROM note_chunks_fts WHERE note_id = ?", (note_id,))
                except sqlite3.OperationalError:
                    pass
            else:
                self.conn.execute(
                    "UPDATE notes SET is_deleted = 1, deleted_at = ? WHERE id = ?",
                    (_now_ms(), note_id),
                )
        return True

    def restore_note(self, note_id: str) -> bool:
        if not self.get_note(note_id, include_deleted=True):
            return False
        with self._lock, self.conn:
            cursor = self.conn.execute(
                "UPDATE notes SET is_deleted = 0, deleted_at = NULL WHERE id = ?", (note_id,)
            )
        return cursor.rowcount > 0

    # ------------------------------------------------------------------ lookups
    def list_categories(self) -> List[Dict[str, Any]]:
        with self._lock:
            rows = self.conn.execute(
                "SELECT c.*, (SELECT COUNT(*) FROM notes n WHERE n.category = c.id AND n.is_deleted = 0) AS note_count "
                "FROM categories c ORDER BY c.level, c.sortOrder, c.name"
            ).fetchall()
        return [dict(row) for row in rows]

    def list_tags(self) -> List[Dict[str, Any]]:
        with self._lock:
            rows = self.conn.execute(
                "SELECT t.*, (SELECT COUNT(*) FROM notes n WHERE n.is_deleted = 0 AND n.tags LIKE '%\"' || t.name || '\"%') AS counted "
                "FROM tags t ORDER BY counted DESC, t.name"
            ).fetchall()
        return [dict(row) for row in rows]

    def list_tasks(self, status: Optional[str] = "open", limit: int = 50) -> List[Dict[str, Any]]:
        query = "SELECT * FROM tasks"
        args: List[Any] = []
        if status:
            query += " WHERE status = ?"
            args.append(status)
        query += " ORDER BY CASE priority WHEN 'high' THEN 0 WHEN 'normal' THEN 1 ELSE 2 END, due_at IS NULL, due_at, created_at DESC LIMIT ?"
        args.append(max(1, min(limit, 500)))
        with self._lock:
            rows = self.conn.execute(query, args).fetchall()
        return [dict(row) for row in rows]

    def create_task(
        self,
        title: str,
        due_at: Optional[int] = None,
        detail: Optional[str] = None,
        priority: str = "normal",
        source: str = "cli",
        linked_note_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        task_id = str(uuid.uuid4())
        now = _now_ms()
        with self._lock, self.conn:
            self.conn.execute(
                "INSERT INTO tasks(id, title, detail, due_at, status, priority, source, linked_note_id, "
                "created_at, updated_at) VALUES (?,?,?,?,?,?,?,?,?,?)",
                (task_id, title, detail, due_at, "open", priority, source, linked_note_id, now, now),
            )
        return self.get_task(task_id) or {}

    def get_task(self, task_id: str) -> Optional[Dict[str, Any]]:
        with self._lock:
            row = self.conn.execute("SELECT * FROM tasks WHERE id = ?", (task_id,)).fetchone()
        return dict(row) if row else None

    def complete_task(self, task_id: str) -> bool:
        if not self.get_task(task_id):
            return False
        with self._lock, self.conn:
            cursor = self.conn.execute(
                "UPDATE tasks SET status = 'done', completed_at = ?, updated_at = ? WHERE id = ?",
                (_now_ms(), _now_ms(), task_id),
            )
        return cursor.rowcount > 0

    def list_memories(self, layer: Optional[str] = None, limit: int = 50) -> List[Dict[str, Any]]:
        query = "SELECT * FROM memories WHERE status = 'active'"
        args: List[Any] = []
        if layer:
            query += " AND layer = ?"
            args.append(layer)
        query += " ORDER BY importance DESC, updated_at DESC LIMIT ?"
        args.append(max(1, min(limit, 500)))
        with self._lock:
            rows = self.conn.execute(query, args).fetchall()
        return [dict(row) for row in rows]

    def list_automations(self) -> List[Dict[str, Any]]:
        with self._lock:
            rows = self.conn.execute(
                "SELECT * FROM automations ORDER BY enabled DESC, next_run_at IS NULL, next_run_at"
            ).fetchall()
        return [dict(row) for row in rows]

    def list_skills(self) -> List[Dict[str, Any]]:
        with self._lock:
            rows = self.conn.execute("SELECT * FROM skills ORDER BY name").fetchall()
        return [dict(row) for row in rows]

    def stats(self) -> Dict[str, Any]:
        with self._lock:
            notes = self.conn.execute("SELECT COUNT(*) FROM notes WHERE is_deleted = 0").fetchone()[0]
            tasks = self.conn.execute("SELECT COUNT(*) FROM tasks WHERE status = 'open'").fetchone()[0]
            memories = self.conn.execute("SELECT COUNT(*) FROM memories WHERE status = 'active'").fetchone()[0]
            chunks = self.conn.execute("SELECT COUNT(*) FROM note_chunks").fetchone()[0]
        return {
            "dbPath": str(self.db_path),
            "notes": notes,
            "openTasks": tasks,
            "memories": memories,
            "chunks": chunks,
            "schemaVersion": SCHEMA_VERSION,
        }

    def close(self) -> None:
        with self._lock:
            self.conn.close()

    # ------------------------------------------------------------------ internals
    def _note(self, row: sqlite3.Row) -> Dict[str, Any]:
        note = dict(row)
        note["tags"] = _json(note.get("tags"), [])
        note["keywords"] = _json(note.get("keywords"), [])
        note["meta"] = _json(note.get("meta"), {})
        for key in ("created_at", "updated_at", "deleted_at"):
            if note.get(key):
                note[key.replace("_at", "") + "At" if key != "created_at" else "createdAt"] = datetime.fromtimestamp(
                    note[key] / 1000
                ).isoformat()
        return note

    def _sync_tags(self, tags: Iterable[str]) -> None:
        for tag in tags:
            name = tag.strip()
            if not name:
                continue
            self.conn.execute(
                "INSERT OR IGNORE INTO tags(id, name, usage_count) VALUES (?,?,1)",
                (str(uuid.uuid4()), name),
            )

    def _index_note(self, note: Dict[str, Any]) -> None:
        note_id = note["id"]
        content = note.get("content") or ""
        title = note.get("title") or ""
        if not content.strip():
            return
        chunks: List[Dict[str, Any]] = []
        current: List[str] = []
        length = 0
        for paragraph in re.split(r"\n\s*\n", content):
            if length + len(paragraph) > 1600 and current:
                chunks.append(self._chunk(note_id, len(chunks), title, "\n\n".join(current)))
                current = [current[-1]] if current else []
                length = len(current[0]) if current else 0
            current.append(paragraph)
            length += len(paragraph)
        if current:
            chunks.append(self._chunk(note_id, len(chunks), title, "\n\n".join(current)))
        with self._lock, self.conn:
            self.conn.execute("DELETE FROM note_chunks WHERE note_id = ?", (note_id,))
            try:
                self.conn.execute("DELETE FROM note_chunks_fts WHERE note_id = ?", (note_id,))
            except sqlite3.OperationalError:
                pass
            for chunk in chunks:
                self.conn.execute(
                    "INSERT INTO note_chunks(id, note_id, ordinal, heading, content, fts_text, token_count, content_hash, created_at) "
                    "VALUES (?,?,?,?,?,?,?,?,?)",
                    (
                        chunk["id"], note_id, chunk["ordinal"], title, chunk["content"],
                        chunk["fts_text"], len(chunk["content"]), chunk["hash"], _now_ms(),
                    ),
                )
                try:
                    self.conn.execute(
                        "INSERT INTO note_chunks_fts(chunk_id, note_id, fts_text) VALUES (?,?,?)",
                        (chunk["id"], note_id, chunk["fts_text"]),
                    )
                except sqlite3.OperationalError:
                    pass

    def _chunk(self, note_id: str, ordinal: int, heading: str, content: str) -> Dict[str, Any]:
        return {
            "id": f"{note_id}:{ordinal}",
            "ordinal": ordinal,
            "content": content,
            "fts_text": _bigrams(f"{heading} {content}"),
            "hash": hashlib.sha256(content.encode("utf-8")).hexdigest(),
        }

    @staticmethod
    def _snippet(content: str, query: str) -> str:
        index = content.lower().find(query.lower())
        if index < 0:
            return content[:160]
        start = max(0, index - 60)
        return ("…" if start else "") + content[start:start + 200].strip() + "…"
