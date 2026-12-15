# Copyright (c) 2026 litongshuai
# SPDX-License-Identifier: Apache-2.0
from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from opennote_engine.parsing import parse_bytes  # noqa: E402
from opennote_engine.pdf_markdown import (  # noqa: E402
    _is_data_table,
    _layout_table_text,
    pdf_to_markdown,
)


class PdfMarkdownTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.pdf = (Path(__file__).parent / "fixtures" / "sample.pdf").read_bytes()

    def test_structure_headings_paragraphs_tables_and_lists(self) -> None:
        result = pdf_to_markdown(self.pdf)
        self.assertEqual(result.pages, 2)
        markdown = result.markdown
        self.assertIn("# 季度交付报告", markdown)
        self.assertIn("## 一、项目概览", markdown)
        self.assertIn("## 二、数据表", markdown)
        self.assertIn("## 三、结论", markdown)
        self.assertIn(
            "本季度完成了文档导入链路的梳理与重构，重点解决段落丢失、表格被拆散以及标题层级不清晰的问题。",
            markdown,
        )
        self.assertIn("| 编号 | 名称 | 数量 |", markdown)
        self.assertIn("| 2 | 校验样本 | 1 |", markdown)
        self.assertIn("- 标题和段落应保留", markdown)
        self.assertIn("- 页码和页眉应移除", markdown)

    def test_running_header_footer_and_page_numbers_are_removed(self) -> None:
        markdown = pdf_to_markdown(self.pdf).markdown
        self.assertNotIn("OpenNote 测试文档", markdown)
        self.assertNotIn("第 1 页", markdown)
        self.assertNotIn("第 2 页", markdown)

    def test_ambiguous_multiline_tables_fall_back_to_rows(self) -> None:
        rows = [
            ["菜单", "说明"],
            ["[1]用户\n[2]远程", "第一行\n第二行"],
        ]
        self.assertFalse(_is_data_table(rows))
        self.assertIn("菜单 ｜ 说明", _layout_table_text(rows))
        self.assertIn("[1]用户 / [2]远程", _layout_table_text(rows))

    def test_parse_bytes_reports_structured_layout(self) -> None:
        result = parse_bytes(self.pdf, "sample.pdf", "application/pdf")
        self.assertEqual(result["metadata"]["layout"], "structured")
        self.assertEqual(result["pages"], 2)
        self.assertIn("# 季度交付报告", result["text"])


if __name__ == "__main__":
    unittest.main()
