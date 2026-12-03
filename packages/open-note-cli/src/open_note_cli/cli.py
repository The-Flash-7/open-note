# Copyright (c) 2026 litongshuai
# SPDX-License-Identifier: MIT OR Apache-2.0
"""OpenNote CLI 0.4.0 — dependency-free and schema-compatible with the app."""
from __future__ import annotations

import argparse
import json
import sys
import unicodedata
from datetime import datetime
from pathlib import Path
from typing import Any, Dict, List, Optional

from open_note_core import OpenNoteStore, __version__ as core_version

__version__ = "0.4.0"


def _display_width(value: str) -> int:
    return sum(2 if unicodedata.east_asian_width(char) in "WF" else 1 for char in value)


def _truncate(value: str, width: int) -> str:
    if _display_width(value) <= width:
        return value
    out: List[str] = []
    used = 0
    for char in value:
        char_width = 2 if unicodedata.east_asian_width(char) in "WF" else 1
        if used + char_width > max(0, width - 1):
            break
        out.append(char)
        used += char_width
    return "".join(out) + "…"


def _print_table(rows: List[Dict[str, Any]], columns: List[tuple[str, str]]) -> None:
    if not rows:
        print("（空）")
        return
    widths = [_display_width(title) for _, title in columns]
    for row in rows:
        for index, (key, _) in enumerate(columns):
            value = str(row.get(key, "") if row.get(key) is not None else "")
            widths[index] = min(48, max(widths[index], _display_width(value)))
    header = "  ".join(
        title + " " * (widths[i] - _display_width(title))
        for i, (_, title) in enumerate(columns)
    )
    print(header)
    print("  ".join("-" * width for width in widths))
    for row in rows:
        cells = []
        for index, (key, _) in enumerate(columns):
            value = str(row.get(key, "") if row.get(key) is not None else "")
            value = _truncate(value, widths[index])
            cells.append(value + " " * (widths[index] - _display_width(value)))
        print("  ".join(cells))


def _format_time(value: Any) -> str:
    if isinstance(value, (int, float)):
        return datetime.fromtimestamp(value / 1000).strftime("%Y-%m-%d %H:%M")
    return str(value or "")


def _parse_time(value: Optional[str]) -> Optional[int]:
    if not value:
        return None
    for fmt in ("%Y-%m-%d %H:%M", "%Y-%m-%d", "%Y/%m/%d %H:%M", "%Y/%m/%d"):
        try:
            return int(datetime.strptime(value, fmt).timestamp() * 1000)
        except ValueError:
            continue
    raise SystemExit(f"无法解析时间：{value}（示例：2026-12-01 15:00）")


def _note_view(note: Dict[str, Any]) -> Dict[str, Any]:
    return {
        key: note.get(key)
        for key in (
            "id", "title", "format", "category", "tags", "summary",
            "updated_at", "is_favorite", "is_deleted", "source_url",
        )
    }


def _read_content(args: argparse.Namespace) -> Optional[str]:
    if getattr(args, "file", None):
        return Path(args.file).read_text(encoding="utf-8")
    return getattr(args, "content", None)


def _add_common_options(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--db", default=argparse.SUPPRESS, help="path to opennote.db")
    parser.add_argument(
        "--json",
        action="store_true",
        default=argparse.SUPPRESS,
        help="machine-readable JSON output",
    )


def _leaf(
    parent: argparse._SubParsersAction, name: str, **kwargs: Any
) -> argparse.ArgumentParser:
    parser = parent.add_parser(name, **kwargs)
    _add_common_options(parser)
    return parser


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="opennote",
        description="OpenNote CLI — notes, tasks, memory and automations",
    )
    parser.add_argument(
        "--version",
        action="version",
        version=f"opennote {__version__} (core {core_version})",
    )
    parser.add_argument("--db", help="path to opennote.db")
    parser.add_argument("--json", action="store_true", help="machine-readable JSON output")
    sub = parser.add_subparsers(dest="command", required=True)

    note = sub.add_parser("note", help="笔记")
    note_sub = note.add_subparsers(dest="note_command", required=True)

    listing = _leaf(note_sub, "list", help="列出笔记")
    listing.add_argument("--limit", type=int, default=20)
    listing.add_argument("--category")
    listing.add_argument("--favorite", action="store_true")
    listing.add_argument("--trash", action="store_true")

    search = _leaf(note_sub, "search", help="搜索笔记")
    search.add_argument("query")
    search.add_argument("--limit", type=int, default=10)

    show = _leaf(note_sub, "show", help="查看笔记")
    show.add_argument("note_id")

    create = _leaf(note_sub, "create", help="创建笔记")
    create.add_argument("title")
    create_content = create.add_mutually_exclusive_group()
    create_content.add_argument("--content", default="")
    create_content.add_argument("--file")
    create.add_argument("--category")
    create.add_argument("--tag", action="append", default=[])
    create.add_argument(
        "--format", default="markdown", choices=["markdown", "plainText", "code"]
    )

    edit = _leaf(note_sub, "edit", help="编辑笔记")
    edit.add_argument("note_id")
    edit.add_argument("--title")
    edit_content = edit.add_mutually_exclusive_group()
    edit_content.add_argument("--content")
    edit_content.add_argument("--file")
    edit.add_argument("--category")
    edit_favorite = edit.add_mutually_exclusive_group()
    edit_favorite.add_argument(
        "--favorite", dest="favorite", action="store_true", default=None
    )
    edit_favorite.add_argument(
        "--no-favorite", dest="favorite", action="store_false", default=None
    )

    delete = _leaf(note_sub, "delete", help="删除笔记")
    delete.add_argument("note_id")
    delete.add_argument("--hard", action="store_true")

    restore = _leaf(note_sub, "restore", help="恢复笔记")
    restore.add_argument("note_id")

    task = sub.add_parser("task", help="任务")
    task_sub = task.add_subparsers(dest="task_command", required=True)
    task_list = _leaf(task_sub, "list", help="列出任务")
    task_list.add_argument("--status", default="open")
    task_list.add_argument("--limit", type=int, default=30)
    task_add = _leaf(task_sub, "add", help="添加任务")
    task_add.add_argument("title")
    task_add.add_argument("--due")
    task_add.add_argument("--detail")
    task_add.add_argument(
        "--priority", default="normal", choices=["low", "normal", "high"]
    )
    task_done = _leaf(task_sub, "done", help="完成任务")
    task_done.add_argument("task_id")

    memory = sub.add_parser("memory", help="记忆")
    memory_sub = memory.add_subparsers(dest="memory_command", required=True)
    memory_list = _leaf(memory_sub, "list", help="列出记忆")
    memory_list.add_argument("--layer")
    memory_list.add_argument("--limit", type=int, default=30)

    skill = sub.add_parser("skill", help="技能")
    skill_sub = skill.add_subparsers(dest="skill_command", required=True)
    _leaf(skill_sub, "list", help="列出技能")

    automation = sub.add_parser("automation", help="自动化")
    automation_sub = automation.add_subparsers(dest="automation_command", required=True)
    _leaf(automation_sub, "list", help="列出自动化")

    db = sub.add_parser("db", help="数据库")
    db_sub = db.add_subparsers(dest="db_command", required=True)
    _leaf(db_sub, "path", help="显示数据库路径")
    _leaf(db_sub, "stats", help="显示数据库统计")

    return parser


def main(argv: Optional[List[str]] = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    store = OpenNoteStore(args.db)

    try:
        if args.command == "note":
            if args.note_command == "list":
                notes = store.list_notes(
                    limit=args.limit,
                    category=args.category,
                    favorite=args.favorite,
                    deleted=args.trash,
                )
                if args.json:
                    print(json.dumps(notes, ensure_ascii=False, indent=2))
                else:
                    _print_table(
                        [{**note, "updated": _format_time(note.get("updated_at"))} for note in notes],
                        [("id", "ID"), ("title", "标题"), ("category", "分类"), ("updated", "更新时间")],
                    )
            elif args.note_command == "search":
                notes = store.search_notes(args.query, limit=args.limit)
                if args.json:
                    print(json.dumps(notes, ensure_ascii=False, indent=2))
                else:
                    _print_table(
                        [{**note, "snippet": (note.get("snippet") or "")[:60]} for note in notes],
                        [("id", "ID"), ("title", "标题"), ("snippet", "摘要")],
                    )
            elif args.note_command == "show":
                note = store.get_note(args.note_id, include_deleted=True)
                if not note:
                    print(f"笔记 {args.note_id} 不存在", file=sys.stderr)
                    return 1
                if args.json:
                    print(json.dumps(note, ensure_ascii=False, indent=2))
                else:
                    print(f"# {note['title']}\nID: {note['id']}\n分类: {note.get('category') or '未分类'}\n")
                    print(note.get("content") or "")
            elif args.note_command == "create":
                content = _read_content(args) or ""
                note = store.create_note(
                    args.title,
                    content,
                    format=args.format,
                    category=args.category,
                    tags=args.tag,
                    source_type="cli",
                )
                print(json.dumps(_note_view(note), ensure_ascii=False, indent=2) if args.json else f"已创建：{note['id']}  {note['title']}")
            elif args.note_command == "edit":
                content = _read_content(args)
                if (
                    args.title is None
                    and content is None
                    and args.category is None
                    and args.favorite is None
                ):
                    print(
                        "至少指定一个要修改的字段：--title、--content、--file、--category 或 --favorite",
                        file=sys.stderr,
                    )
                    return 2
                note = store.update_note(
                    args.note_id,
                    title=args.title,
                    content=content,
                    category=args.category,
                    favorite=args.favorite,
                )
                if not note:
                    print(f"笔记 {args.note_id} 不存在", file=sys.stderr)
                    return 1
                print(
                    json.dumps(_note_view(note), ensure_ascii=False, indent=2)
                    if args.json
                    else f"已更新：{note['title']}"
                )
            elif args.note_command == "delete":
                if not store.delete_note(args.note_id, hard=args.hard):
                    print(f"笔记 {args.note_id} 不存在", file=sys.stderr)
                    return 1
                print("已永久删除" if args.hard else "已移入回收站")
            elif args.note_command == "restore":
                if not store.restore_note(args.note_id):
                    print(f"笔记 {args.note_id} 不存在", file=sys.stderr)
                    return 1
                print("已恢复")
        elif args.command == "task":
            if args.task_command == "list":
                tasks = store.list_tasks(status=args.status, limit=args.limit)
                if args.json:
                    print(json.dumps(tasks, ensure_ascii=False, indent=2))
                else:
                    _print_table(
                        [{**task, "due": _format_time(task.get("due_at"))} for task in tasks],
                        [("id", "ID"), ("title", "任务"), ("due", "截止"), ("priority", "优先级")],
                    )
            elif args.task_command == "add":
                task = store.create_task(
                    args.title,
                    due_at=_parse_time(args.due),
                    detail=args.detail,
                    priority=args.priority,
                )
                print(json.dumps(task, ensure_ascii=False, indent=2) if args.json else f"已创建任务：{task['id']}  {task['title']}")
            elif args.task_command == "done":
                if not store.complete_task(args.task_id):
                    print(f"任务 {args.task_id} 不存在", file=sys.stderr)
                    return 1
                print("已完成")
        elif args.command == "memory":
            memories = store.list_memories(layer=args.layer, limit=args.limit)
            if args.json:
                print(json.dumps(memories, ensure_ascii=False, indent=2))
            else:
                _print_table(memories, [("layer", "层级"), ("kind", "类型"), ("title", "标题"), ("content", "内容")])
        elif args.command == "skill":
            skills = store.list_skills()
            if args.json:
                print(json.dumps(skills, ensure_ascii=False, indent=2))
            else:
                _print_table(skills, [("name", "技能"), ("version", "版本"), ("source", "来源"), ("description", "说明")])
        elif args.command == "automation":
            automations = store.list_automations()
            if args.json:
                print(json.dumps(automations, ensure_ascii=False, indent=2))
            else:
                _print_table(
                    [{**a, "next": _format_time(a.get("next_run_at"))} for a in automations],
                    [("name", "名称"), ("enabled", "启用"), ("next", "下次运行"), ("status", "状态")],
                )
        elif args.command == "db":
            if args.db_command == "path":
                if args.json:
                    print(
                        json.dumps(
                            {"dbPath": str(store.db_path)}, ensure_ascii=False, indent=2
                        )
                    )
                else:
                    print(store.db_path)
            else:
                print(json.dumps(store.stats(), ensure_ascii=False, indent=2))
        return 0
    finally:
        store.close()


if __name__ == "__main__":
    raise SystemExit(main())
