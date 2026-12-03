# Copyright (c) 2026 litongshuai
# SPDX-License-Identifier: MIT OR Apache-2.0
"""OpenNote MCP server 0.4.0.

The server is a thin adapter over the same SQLite schema as the app. It never
runs the Agent itself; MCP clients own their own model orchestration.
"""
from __future__ import annotations

import argparse
import json
import os
from datetime import datetime
from typing import List, Optional

from mcp.server.fastmcp import FastMCP
from open_note_core import OpenNoteStore

__version__ = "0.4.0"

# FastMCP 1.x does not expose a version argument; set the low-level server
# metadata so MCP clients see the package version, not the SDK version.
mcp = FastMCP("open-note-mcp")
try:
    mcp._mcp_server.version = __version__
except AttributeError:
    pass
_store: Optional[OpenNoteStore] = None


def store() -> OpenNoteStore:
    global _store
    if _store is None:
        _store = OpenNoteStore(os.environ.get("OPENNOTE_DB"))
    return _store


def _json(value) -> str:
    return json.dumps(value, ensure_ascii=False, default=str)


@mcp.tool(name="search_notes")
def search_notes(query: str, limit: int = 10) -> str:
    """Search notes by keyword and chunk index. Returns id, title and snippet."""
    return _json(store().search_notes(query, limit=limit))


@mcp.tool(name="list_notes")
def list_notes(
    limit: int = 20,
    category: str = None,
    favorite: bool = False,
    include_deleted: bool = False,
) -> str:
    """List notes ordered by pinned and updated time."""
    return _json(
        store().list_notes(
            limit=limit,
            category=category,
            favorite=favorite,
            deleted=include_deleted,
        )
    )


@mcp.tool(name="get_note")
def get_note(note_id: str) -> str:
    """Read a note's full content and metadata."""
    note = store().get_note(note_id, include_deleted=True)
    return _json(note) if note else f"笔记 {note_id} 不存在"


@mcp.tool(name="create_note")
def create_note(
    title: str,
    content: str = "",
    category: str = None,
    tags: List[str] = None,
    format: str = "markdown",
) -> str:
    """Create a note in the local OpenNote database."""
    return _json(
        store().create_note(
            title,
            content,
            format=format,
            category=category,
            tags=tags or [],
            source_type="mcp",
        )
    )


@mcp.tool(name="update_note")
def update_note(
    note_id: str,
    title: str = None,
    content: str = None,
    category: str = None,
    favorite: bool = None,
) -> str:
    """Update a note's title, content, category or favorite state."""
    note = store().update_note(
        note_id,
        title=title,
        content=content,
        category=category,
        favorite=favorite,
    )
    return _json(note) if note else f"笔记 {note_id} 不存在"


@mcp.tool(name="delete_note")
def delete_note(note_id: str, hard: bool = False) -> str:
    """Move a note to trash (or permanently delete with hard=true)."""
    if not store().delete_note(note_id, hard=hard):
        return f"笔记 {note_id} 不存在"
    return "已永久删除" if hard else "已移入回收站"


@mcp.tool(name="restore_note")
def restore_note(note_id: str) -> str:
    """Restore a note from trash."""
    if not store().restore_note(note_id):
        return f"笔记 {note_id} 不存在"
    return "已恢复"


@mcp.tool(name="list_categories")
def list_categories() -> str:
    """List categories with note counts."""
    return _json(store().list_categories())


@mcp.tool(name="list_tags")
def list_tags() -> str:
    """List tags with usage counts."""
    return _json(store().list_tags())


@mcp.tool(name="list_tasks")
def list_tasks(status: str = "open", limit: int = 30) -> str:
    """List tasks by status (open/done/cancelled)."""
    return _json(store().list_tasks(status=status, limit=limit))


@mcp.tool(name="create_task")
def create_task(
    title: str,
    due_at: str = None,
    detail: str = None,
    priority: str = "normal",
    note_id: str = None,
) -> str:
    """Create a task. due_at accepts ISO 8601 or a Unix millisecond timestamp."""
    due: Optional[int] = None
    if due_at:
        try:
            due = int(float(due_at))
        except ValueError:
            due = int(datetime.fromisoformat(due_at).timestamp() * 1000)
    return _json(
        store().create_task(
            title,
            due_at=due,
            detail=detail,
            priority=priority,
            source="mcp",
            linked_note_id=note_id,
        )
    )


@mcp.tool(name="complete_task")
def complete_task(task_id: str) -> str:
    """Mark a task as done."""
    if not store().complete_task(task_id):
        return f"任务 {task_id} 不存在"
    return "已完成"


@mcp.tool(name="list_memories")
def list_memories(layer: str = None, limit: int = 30) -> str:
    """List long-term memories (semantic/episodic/procedural)."""
    return _json(store().list_memories(layer=layer, limit=limit))


@mcp.tool(name="list_skills")
def list_skills() -> str:
    """List installed skills."""
    return _json(store().list_skills())


@mcp.tool(name="list_automations")
def list_automations() -> str:
    """List automations with next run and status."""
    return _json(store().list_automations())


@mcp.tool(name="open_note_db")
def open_note_db() -> str:
    """Show the database path and record counts."""
    return _json(store().stats())


@mcp.resource("opennote://stats")
def resource_stats() -> str:
    """OpenNote database statistics."""
    return _json(store().stats())


@mcp.resource("opennote://recent-notes")
def resource_recent() -> str:
    """The 10 most recently updated notes."""
    return _json(store().list_notes(limit=10))


@mcp.prompt(name="weekly_review")
def weekly_review_prompt() -> str:
    """A prompt template for reviewing the week's notes and tasks."""
    return (
        "请阅读 OpenNote 中最近一周的笔记与未完成任务，按以下结构输出：\n"
        "1. 本周一句话总结\n2. 可验证的成果\n3. 阻塞与原因\n"
        "4. 学到的东西\n5. 下周三个重点（每项给出第一步）\n6. 决定放弃或推迟的事\n"
        "请使用 search_notes / list_notes / list_tasks 获取真实数据，不要编造。"
    )


def main() -> None:
    parser = argparse.ArgumentParser(description="OpenNote MCP server")
    parser.add_argument("--db", help="path to opennote.db")
    parser.add_argument("--version", action="store_true")
    args = parser.parse_args()
    if args.version:
        print(f"open-note-mcp {__version__}")
        return
    if args.db:
        os.environ["OPENNOTE_DB"] = args.db
    mcp.run()


if __name__ == "__main__":
    main()
