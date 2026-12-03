# Copyright (c) 2026 litongshuai
# SPDX-License-Identifier: MIT OR Apache-2.0
from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CORE = ROOT / "packages" / "open-note-core" / "src"
CLI = ROOT / "packages" / "open-note-cli" / "src"


class CliTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.db = str(Path(self.tmp.name) / "cli.db")
        self.env = dict(os.environ)
        self.env["PYTHONPATH"] = f"{CORE}:{CLI}"

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def run_cli(self, *args: str, check: bool = True) -> subprocess.CompletedProcess[str]:
        result = subprocess.run(
            [sys.executable, "-m", "open_note_cli.cli", *args],
            cwd=ROOT,
            env=self.env,
            text=True,
            capture_output=True,
        )
        if check and result.returncode != 0:
            self.fail(f"command failed: {result.args}\n{result.stderr}")
        return result

    def run_json(self, *args: str):
        return json.loads(self.run_cli(*args).stdout)

    def test_version(self) -> None:
        result = self.run_cli("--version")
        self.assertIn("opennote 0.4.0", result.stdout)
        self.assertIn("core 0.4.0", result.stdout)

    def test_note_lifecycle_with_options_after_subcommand(self) -> None:
        created = self.run_json(
            "note", "create", "周会纪要",
            "--content", "第一段：发布计划。\n\n第二段：搜索验证。",
            "--tag", "work", "--category", "meeting",
            "--db", self.db, "--json",
        )
        note_id = created["id"]
        self.assertEqual(created["tags"], ["work"])

        listed = self.run_json("note", "list", "--db", self.db, "--json")
        self.assertEqual(listed[0]["id"], note_id)
        self.assertEqual(self.run_json("--db", self.db, "db", "stats")["notes"], 1)

        found = self.run_json(
            "note", "search", "发布", "--db", self.db, "--json"
        )
        self.assertEqual(found[0]["id"], note_id)

        shown = self.run_cli("note", "show", note_id, "--db", self.db)
        self.assertIn("周会纪要", shown.stdout)
        self.assertIn("发布计划", shown.stdout)

        edited = self.run_json(
            "note", "edit", note_id, "--title", "周会纪要（定稿）",
            "--favorite", "--db", self.db, "--json",
        )
        self.assertEqual(edited["title"], "周会纪要（定稿）")
        self.assertEqual(edited["is_favorite"], 1)
        self.assertEqual(
            len(self.run_json("note", "list", "--favorite", "--db", self.db, "--json")), 1
        )

        self.run_cli("note", "edit", note_id, "--no-favorite", "--db", self.db)
        self.assertEqual(
            self.run_json("note", "list", "--favorite", "--db", self.db, "--json"), []
        )

        self.run_cli("note", "delete", note_id, "--db", self.db)
        self.assertEqual(len(self.run_json("note", "list", "--trash", "--db", self.db, "--json")), 1)
        self.run_cli("note", "restore", note_id, "--db", self.db)
        self.assertEqual(len(self.run_json("note", "list", "--db", self.db, "--json")), 1)
        self.run_cli("note", "delete", note_id, "--hard", "--db", self.db)
        self.assertEqual(self.run_json("--db", self.db, "db", "stats")["notes"], 0)

    def test_create_from_file_and_missing_objects(self) -> None:
        content = Path(self.tmp.name) / "content.md"
        content.write_text("来自文件的内容", encoding="utf-8")
        note = self.run_json(
            "note", "create", "文件笔记", "--file", str(content),
            "--format", "plainText", "--db", self.db, "--json",
        )
        self.assertEqual(note["format"], "plainText")

        missing = "00000000-0000-0000-0000-000000000000"
        self.assertEqual(
            self.run_cli("note", "delete", missing, "--db", self.db, check=False).returncode, 1
        )
        self.assertEqual(
            self.run_cli("note", "restore", missing, "--db", self.db, check=False).returncode, 1
        )
        self.assertEqual(
            self.run_cli("note", "edit", note["id"], "--db", self.db, check=False).returncode, 2
        )

    def test_task_lifecycle(self) -> None:
        task = self.run_json(
            "task", "add", "跟进设计稿", "--due", "2026-12-04 18:00",
            "--priority", "high", "--detail", "确认移动端",
            "--db", self.db, "--json",
        )
        self.assertEqual(task["priority"], "high")
        self.assertIsNotNone(task["due_at"])

        listed = self.run_json("task", "list", "--db", self.db, "--json")
        self.assertEqual(listed[0]["id"], task["id"])
        self.run_cli("task", "done", task["id"], "--db", self.db)
        self.assertEqual(
            len(self.run_json("task", "list", "--status", "done", "--db", self.db, "--json")), 1
        )
        self.assertEqual(
            self.run_cli("task", "done", "missing", "--db", self.db, check=False).returncode, 1
        )

    def test_empty_collections_and_db_path(self) -> None:
        self.assertEqual(self.run_json("memory", "list", "--db", self.db, "--json"), [])
        self.assertEqual(self.run_json("skill", "list", "--db", self.db, "--json"), [])
        self.assertEqual(self.run_json("automation", "list", "--db", self.db, "--json"), [])
        path = self.run_json("db", "path", "--db", self.db, "--json")
        self.assertEqual(path["dbPath"], self.db)
