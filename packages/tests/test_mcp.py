# Copyright (c) 2026 litongshuai
# SPDX-License-Identifier: MIT OR Apache-2.0
from __future__ import annotations

import asyncio
import importlib.util
import json
import os
import sys
import tempfile
import unittest
from contextlib import asynccontextmanager
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CORE = ROOT / "packages" / "open-note-core" / "src"
MCP = ROOT / "packages" / "open-note-mcp" / "src"


def _has_mcp() -> bool:
    return importlib.util.find_spec("mcp") is not None


@unittest.skipUnless(_has_mcp(), "mcp package is not installed")
class McpServerTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.db = str(Path(self.tmp.name) / "mcp.db")

    def tearDown(self) -> None:
        self.tmp.cleanup()

    @asynccontextmanager
    async def server(self):
        from mcp import ClientSession, StdioServerParameters
        from mcp.client.stdio import stdio_client

        env = dict(os.environ)
        env["PYTHONPATH"] = f"{CORE}:{MCP}"
        params = StdioServerParameters(
            command=sys.executable,
            args=["-m", "open_note_mcp", "--db", self.db],
            env=env,
        )
        async with stdio_client(params) as (read, write):
            async with ClientSession(read, write) as session:
                init = await session.initialize()
                yield session, init

    async def call(self, session, name: str, arguments: dict | None = None):
        result = await session.call_tool(name, arguments or {})
        text = result.content[0].text if result.content else ""
        try:
            return json.loads(text)
        except json.JSONDecodeError:
            return text

    def test_version_and_tool_surface(self) -> None:
        async def scenario() -> None:
            async with self.server() as (session, init):
                self.assertEqual(init.serverInfo.name, "open-note-mcp")
                self.assertEqual(init.serverInfo.version, "0.4.0")
                tools = await session.list_tools()
                names = {tool.name for tool in tools.tools}
                expected = {
                    "search_notes", "list_notes", "get_note", "create_note",
                    "update_note", "delete_note", "restore_note",
                    "list_categories", "list_tags", "list_tasks",
                    "create_task", "complete_task", "list_memories",
                    "list_skills", "list_automations", "open_note_db",
                }
                self.assertEqual(names, expected)

        asyncio.run(scenario())

    def test_note_task_and_resource_lifecycle(self) -> None:
        async def scenario() -> None:
            async with self.server() as (session, _):
                note = await self.call(
                    session,
                    "create_note",
                    {
                        "title": "MCP 全量测试",
                        "content": "第一段：发布计划。\n\n第二段：搜索验证。",
                        "category": "test",
                        "tags": ["mcp", "release"],
                    },
                )
                note_id = note["id"]
                self.assertEqual(note["tags"], ["mcp", "release"])

                got = await self.call(session, "get_note", {"note_id": note_id})
                self.assertEqual(got["id"], note_id)
                updated = await self.call(
                    session,
                    "update_note",
                    {
                        "note_id": note_id,
                        "title": "MCP 全量测试（改）",
                        "content": "更新后的内容，包含检索词。",
                        "favorite": False,
                    },
                )
                self.assertEqual(updated["title"], "MCP 全量测试（改）")
                self.assertEqual(updated["is_favorite"], 0)
                listed = await self.call(
                    session, "list_notes", {"category": "test", "limit": 10}
                )
                self.assertEqual(len(listed), 1)
                found = await self.call(
                    session, "search_notes", {"query": "检索词", "limit": 5}
                )
                self.assertEqual(found[0]["id"], note_id)

                task = await self.call(
                    session,
                    "create_task",
                    {
                        "title": "MCP 任务",
                        "due_at": "2026-12-04T18:00:00+08:00",
                        "priority": "high",
                        "note_id": note_id,
                    },
                )
                self.assertIsNotNone(task["due_at"])
                self.assertEqual(task["linked_note_id"], note_id)
                self.assertEqual(
                    await self.call(session, "complete_task", {"task_id": task["id"]}),
                    "已完成",
                )
                done = await self.call(session, "list_tasks", {"status": "done"})
                self.assertEqual(len(done), 1)

                self.assertEqual((await self.call(session, "open_note_db"))["notes"], 1)
                resources = await session.list_resources()
                self.assertEqual(
                    {str(item.uri) for item in resources.resources},
                    {"opennote://stats", "opennote://recent-notes"},
                )
                recent = await session.read_resource("opennote://recent-notes")
                self.assertEqual(len(json.loads(recent.contents[0].text)), 1)
                prompts = await session.list_prompts()
                self.assertEqual([item.name for item in prompts.prompts], ["weekly_review"])

                self.assertEqual(
                    await self.call(session, "delete_note", {"note_id": note_id}),
                    "已移入回收站",
                )
                deleted = await self.call(
                    session, "list_notes", {"include_deleted": True}
                )
                self.assertEqual(deleted[0]["is_deleted"], 1)
                self.assertEqual(
                    await self.call(session, "restore_note", {"note_id": note_id}),
                    "已恢复",
                )
                self.assertEqual(
                    await self.call(
                        session, "delete_note", {"note_id": note_id, "hard": True}
                    ),
                    "已永久删除",
                )

        asyncio.run(scenario())

    def test_missing_objects_return_messages(self) -> None:
        async def scenario() -> None:
            async with self.server() as (session, _):
                missing = "00000000-0000-0000-0000-000000000000"
                self.assertEqual(
                    await self.call(session, "delete_note", {"note_id": missing}),
                    f"笔记 {missing} 不存在",
                )
                self.assertEqual(
                    await self.call(session, "restore_note", {"note_id": missing}),
                    f"笔记 {missing} 不存在",
                )
                self.assertEqual(
                    await self.call(session, "complete_task", {"task_id": missing}),
                    f"任务 {missing} 不存在",
                )

        asyncio.run(scenario())
