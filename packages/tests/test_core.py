# Copyright (c) 2026 litongshuai
# SPDX-License-Identifier: MIT OR Apache-2.0
from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "packages" / "open-note-core" / "src"))

from open_note_core import OpenNoteStore, SCHEMA_VERSION, __version__  # noqa: E402


class OpenNoteStoreTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.store = OpenNoteStore(Path(self.tmp.name) / "notes.db")

    def tearDown(self) -> None:
        self.store.close()
        self.tmp.cleanup()

    def test_schema_and_note_lifecycle(self) -> None:
        self.assertEqual(SCHEMA_VERSION, 3)
        self.assertEqual(__version__, "0.4.0")

        note = self.store.create_note(
            "周会纪要",
            "第一段：发布计划。\n\n第二段：搜索验证。",
            category="meeting",
            tags=["work", "release"],
        )
        self.assertEqual(note["title"], "周会纪要")
        self.assertEqual(note["tags"], ["work", "release"])
        self.assertEqual(self.store.stats()["notes"], 1)

        found = self.store.search_notes("发布")
        self.assertEqual([item["id"] for item in found], [note["id"]])

        updated = self.store.update_note(note["id"], title="周会纪要（定稿）")
        self.assertIsNotNone(updated)
        self.assertEqual(updated["title"], "周会纪要（定稿）")

        self.assertTrue(self.store.delete_note(note["id"]))
        self.assertIsNone(self.store.get_note(note["id"]))
        self.assertEqual(len(self.store.list_notes(deleted=True)), 1)
        self.assertTrue(self.store.restore_note(note["id"]))
        self.assertEqual(len(self.store.list_notes()), 1)

        self.assertTrue(self.store.delete_note(note["id"], hard=True))
        self.assertFalse(self.store.delete_note(note["id"], hard=True))
        self.assertFalse(self.store.restore_note(note["id"]))
        self.assertEqual(self.store.stats()["notes"], 0)

    def test_task_lifecycle_and_missing_ids(self) -> None:
        task = self.store.create_task("跟进设计稿", due_at=1_800_000_000_000, priority="high")
        self.assertEqual(self.store.list_tasks()[0]["id"], task["id"])
        self.assertTrue(self.store.complete_task(task["id"]))
        self.assertEqual(self.store.list_tasks(status="done")[0]["status"], "done")
        self.assertFalse(self.store.complete_task("missing"))
