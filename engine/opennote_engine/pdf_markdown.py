# Copyright (c) 2026 litongshuai
# SPDX-License-Identifier: Apache-2.0
"""Layout-aware PDF to Markdown extraction.

The old PDF path returned every visual line as a separate paragraph. This module
uses pdfplumber (pdfminer.six for text, pypdfium2 for images) to recover common
document structure without downloading a model:

* running headers, footers and page numbers are removed;
* repeated font-size levels become Markdown headings;
* wrapped lines are merged into paragraphs;
* obvious bullet and numbered items become Markdown lists;
* simple data tables become GFM tables.

It deliberately does not try to be a full layout model. Complex multi-column
layout and decorative tables that cannot be represented as GFM still fall back
to text, which is preferable to silently dropping their contents.
"""
from __future__ import annotations

import io
import re
import statistics
from collections import Counter
from dataclasses import dataclass
from typing import Iterable, Optional

import pdfplumber

_CJK = "\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff"
_CN_PUNCT = "，。；：！？、（）【】《》“”‘’"
_BULLET_CHARS = "•●○◦▪▫■□◆◇▶►➤→–—"
_HEADING_PATTERNS = (
    re.compile(r"^[一二三四五六七八九十百]+、\S"),
    re.compile(r"^第[一二三四五六七八九十百零〇0-9]+[章节篇部分]\S*"),
    re.compile(r"^\d+(?:\.\d+){1,2}\s*\S"),
)
_PAGE_NUMBER_PATTERNS = (
    re.compile(r"^\d{1,4}$"),
    re.compile(r"^第\s*\d+\s*页(?:\s*共\s*\d+\s*页)?$"),
    re.compile(r"^\d{1,4}\s*/\s*\d{1,4}$"),
    re.compile(r"^[-—–]\s*\d{1,4}\s*[-—–]$"),
    re.compile(r"^page\s+\d+(?:\s+of\s+\d+)?$", re.IGNORECASE),
)
_BOLD_FONT_HINT = re.compile(r"(?:bold|black|heavy|demi)", re.IGNORECASE)
_TERMINAL = "。！？!?；;："


@dataclass
class _Line:
    text: str
    x0: float
    x1: float
    top: float
    bottom: float
    size: float
    bold: bool


@dataclass
class _Table:
    rows: list[list[str]]
    bbox: tuple[float, float, float, float]
    data: bool


@dataclass
class _TableGroup:
    rows: list[list[str]]
    bbox: tuple[float, float, float, float]
    data: bool


@dataclass
class PdfMarkdown:
    markdown: str
    pages: int


def pdf_to_markdown(data: bytes) -> PdfMarkdown:
    """Return structured Markdown and the page count for a PDF."""
    if not data:
        return PdfMarkdown("", 0)
    with pdfplumber.open(io.BytesIO(data)) as pdf:
        pages = list(pdf.pages)
        if not pages:
            return PdfMarkdown("", 0)
        raw_lines: list[list[_Line]] = []
        page_tables: list[list[_Table]] = []
        for page in pages:
            raw_lines.append(_read_lines(page))
            page_tables.append(_read_tables(page))

        running = _running_zone_text(pages, raw_lines)
        kept_lines: list[list[_Line]] = []
        page_heights = [float(page.height) for page in pages]
        for page_index, lines in enumerate(raw_lines):
            kept_lines.append(
                [
                    line
                    for line in lines
                    if not _is_running_line(
                        line,
                        page_height=page_heights[page_index],
                        page_index=page_index,
                        running=running,
                    )
                ]
            )

        # A visual table often contains two logical tables side by side (for
        # example the two halves of a parts list). Merge those before removing
        # their text from the page line stream.
        merged_tables: list[list[_TableGroup]] = []
        for tables in page_tables:
            merged_tables.append(_merge_tables(tables))

        body_lines: list[_Line] = []
        page_lines: list[list[_Line]] = []
        for page_index, lines in enumerate(kept_lines):
            tables = merged_tables[page_index]
            visible = [
                line
                for line in lines
                if not any(_line_in_bbox(line, table.bbox) for table in tables)
            ]
            page_lines.append(visible)
            body_lines.extend(visible)

        body_size = _body_size(body_lines)
        page_bodies = [
            _page_body_size(lines, body_size) for lines in page_lines
        ]
        heading_sizes = {
            size
            for page_index, lines in enumerate(page_lines)
            for size in _heading_sizes(lines, page_bodies[page_index])
        }
        size_levels = {
            size: min(index + 1, 6)
            for index, size in enumerate(sorted(heading_sizes, reverse=True))
        }
        fallback_level = min(len(size_levels) + 1, 6)

        blocks: list[str] = []
        current: Optional[str] = None
        current_is_list = False
        current_indent = 0.0
        current_page = -1
        current_last: Optional[_Line] = None
        line_gap = _line_gap(page_lines)

        def flush() -> None:
            nonlocal current, current_is_list, current_last
            if current:
                blocks.append(current)
            current = None
            current_is_list = False
            current_last = None

        def start(text: str, *, page_index: int, line: _Line, is_list: bool) -> None:
            nonlocal current, current_is_list, current_indent, current_page, current_last
            current = text
            current_is_list = is_list
            current_indent = line.x0
            current_page = page_index
            current_last = line

        for page_index, lines in enumerate(page_lines):
            tokens: list[tuple[float, float, object]] = [
                (line.top, line.x0, line) for line in lines
            ]
            tokens.extend(
                (table.bbox[1], table.bbox[0], table)
                for table in merged_tables[page_index]
            )
            tokens.sort(key=lambda item: (item[0], item[1]))

            for _, _, token in tokens:
                if isinstance(token, _TableGroup):
                    flush()
                    table_text = (
                        _markdown_table(token.rows)
                        if token.data
                        else _layout_table_text(token.rows)
                    )
                    if table_text:
                        blocks.append(table_text)
                    continue

                line: _Line = token  # type: ignore[assignment]
                if not line.text.strip():
                    continue

                list_item = _list_item(line.text)
                if list_item is not None:
                    flush()
                    marker, item_text = list_item
                    start(
                        f"{marker} {item_text}",
                        page_index=page_index,
                        line=line,
                        is_list=True,
                    )
                    continue

                heading_level = _heading_level(
                    line,
                    size_levels=size_levels,
                    fallback_level=fallback_level,
                )
                if heading_level is not None:
                    flush()
                    blocks.append(f"{'#' * heading_level} {line.text}")
                    continue

                if current is None:
                    start(line.text, page_index=page_index, line=line, is_list=False)
                    continue

                # A list item may wrap onto a further-indented line, even when
                # the wrapped portion starts after a sentence boundary.
                if current_is_list and line.x0 > current_indent + 1:
                    current = _join_wrapped(current or "", line.text)
                    current_last = line
                    continue

                if _starts_new_block(line.text):
                    flush()
                    start(line.text, page_index=page_index, line=line, is_list=False)
                    continue

                if current.endswith(tuple(_TERMINAL)):
                    flush()
                    start(line.text, page_index=page_index, line=line, is_list=False)
                    continue

                if (
                    current_last is not None
                    and current_page == page_index
                    and line_gap > 0
                    and line.top - current_last.bottom > max(line_gap * 1.6, line.size * 1.2)
                ):
                    flush()
                    start(line.text, page_index=page_index, line=line, is_list=False)
                    continue

                current = _join_wrapped(current or "", line.text)
                current_last = line

        flush()
        text = _join_blocks(blocks)
        return PdfMarkdown(text, len(pages))


def _join_blocks(blocks: list[str]) -> str:
    result: list[str] = []
    for block in blocks:
        value = block.rstrip()
        if not value.strip():
            continue
        if result and _is_list_block(result[-1]) and _is_list_block(value):
            result[-1] = result[-1] + "\n" + value
        else:
            result.append(value)
    return "\n\n".join(result).strip()


def _is_list_block(block: str) -> bool:
    return bool(re.match(r"^\s*(?:[-*+]|\d+[.)])\s+\S", block))


def _read_lines(page: pdfplumber.page.Page) -> list[_Line]:
    result: list[_Line] = []
    for raw in page.extract_text_lines(return_chars=True, strip=True):
        text = _normalize_text(raw.get("text", ""))
        if not text:
            continue
        chars = raw.get("chars") or []
        size = _dominant_size(chars)
        if size <= 0:
            continue
        bold = _is_bold(chars)
        result.append(
            _Line(
                text=text,
                x0=float(raw.get("x0", 0)),
                x1=float(raw.get("x1", 0)),
                top=float(raw.get("top", 0)),
                bottom=float(raw.get("bottom", 0)),
                size=round(size, 1),
                bold=bold,
            )
        )
    return result


def _read_tables(page: pdfplumber.page.Page) -> list[_Table]:
    result: list[_Table] = []
    for table in page.find_tables():
        extracted = table.extract()
        rows = [[_normalize_cell(cell) for cell in row] for row in extracted]
        clean = [
            [cell for cell in row]
            for row in rows
            if any(cell for cell in row)
        ]
        if not clean:
            continue
        result.append(
            _Table(
                rows=clean,
                bbox=tuple(table.bbox),
                data=_is_data_table(rows),
            )
        )
    return result


def _is_data_table(rows: list[list[str]]) -> bool:
    if len(rows) < 2:
        return False
    columns = max((len(row) for row in rows), default=0)
    if columns < 2 or columns > 8:
        return False
    cells = [cell for row in rows for cell in row]
    if not cells:
        return False
    non_empty = sum(1 for cell in cells if cell)
    if non_empty / len(cells) < 0.55:
        return False
    multiline = 0
    max_lines = 1
    for cell in cells:
        lines = [line for line in cell.splitlines() if line.strip()]
        max_lines = max(max_lines, len(lines))
        if len(lines) > 1:
            multiline += 1
    if max_lines > 2:
        return False
    if multiline / max(len(cells), 1) > 0.2:
        return False
    # A table whose cells are basically prose is a page-layout table. Keep it
    # in the line stream instead of flattening paragraphs into narrow cells.
    if max((len(cell) for cell in cells), default=0) > 400:
        return False
    return True


def _merge_tables(tables: list[_Table]) -> list[_TableGroup]:
    groups: list[_TableGroup] = []
    for table in sorted(tables, key=lambda item: (item.bbox[1], item.bbox[0])):
        merged = False
        if table.data:
            for group in groups:
                if not group.data or not _same_header(group.rows, table.rows):
                    continue
                top = max(group.bbox[1], table.bbox[1])
                bottom = min(group.bbox[3], table.bbox[3])
                smaller = min(
                    group.bbox[3] - group.bbox[1], table.bbox[3] - table.bbox[1]
                )
                if smaller <= 0 or (bottom - top) / smaller < 0.5:
                    continue
                group.rows.extend(table.rows[1:])
                group.bbox = (
                    min(group.bbox[0], table.bbox[0]),
                    min(group.bbox[1], table.bbox[1]),
                    max(group.bbox[2], table.bbox[2]),
                    max(group.bbox[3], table.bbox[3]),
                )
                merged = True
                break
        if not merged:
            groups.append(
                _TableGroup(
                    rows=list(table.rows),
                    bbox=table.bbox,
                    data=table.data,
                )
            )
    return groups


def _same_header(left: list[list[str]], right: list[list[str]]) -> bool:
    if not left or not right:
        return False
    return [cell.strip() for cell in left[0]] == [
        cell.strip() for cell in right[0]
    ]


def _running_zone_text(
    pages: list[pdfplumber.page.Page],
    page_lines: list[list[_Line]],
) -> dict[tuple[int, str], int]:
    counts: dict[tuple[int, str], int] = {}
    page_count = len(pages)
    for page_index, lines in enumerate(page_lines):
        height = float(pages[page_index].height)
        for line in lines:
            zone = _zone(line, height)
            if zone is None:
                continue
            key = (zone, _running_key(line.text))
            counts[key] = counts.get(key, 0) + 1
    threshold = max(2, (page_count + 1) // 2)
    return {
        key: count
        for key, count in counts.items()
        if count >= threshold and page_count > 1
    }


def _zone(line: _Line, page_height: float) -> Optional[int]:
    if page_height <= 0:
        return None
    if line.bottom <= page_height * 0.09:
        return 0
    if line.top >= page_height * 0.91:
        return 1
    return None


def _running_key(text: str) -> str:
    normalized = re.sub(r"\s+", " ", text).strip()
    normalized = re.sub(r"\d+", "#", normalized)
    return normalized.casefold()


def _is_running_line(
    line: _Line,
    *,
    page_height: float,
    page_index: int,
    running: dict[tuple[int, str], int],
) -> bool:
    zone = _zone(line, page_height)
    if zone is None:
        return False
    if _is_page_number(line.text):
        return True
    return (zone, _running_key(line.text)) in running


def _is_page_number(text: str) -> bool:
    value = text.strip()
    return any(pattern.match(value) for pattern in _PAGE_NUMBER_PATTERNS)


def _body_size(lines: Iterable[_Line]) -> float:
    counts: Counter[float] = Counter()
    for line in lines:
        if line.text.strip():
            counts[line.size] += len(line.text)
    if not counts:
        return 10.0
    return counts.most_common(1)[0][0]


def _page_body_size(lines: list[_Line], fallback: float) -> float:
    if not lines:
        return fallback
    local = _body_size(lines)
    sizes = {line.size for line in lines if line.text.strip()}
    chars = sum(len(line.text) for line in lines)
    if len(sizes) >= 2 and chars >= 30:
        return local
    return fallback


def _heading_sizes(lines: Iterable[_Line], body_size: float) -> set[float]:
    sizes = {
        line.size
        for line in lines
        if line.text.strip() and line.size >= body_size * 1.15
    }
    return sizes


def _heading_level(
    line: _Line,
    *,
    size_levels: dict[float, int],
    fallback_level: int,
) -> Optional[int]:
    if line.size in size_levels:
        return size_levels[line.size]
    if line.bold and len(line.text) <= 60 and not line.text.endswith(
        tuple(_TERMINAL)
    ):
        return min(fallback_level, 6)
    if (
        len(line.text) <= 40
        and not line.text.endswith(tuple(_TERMINAL))
        and any(pattern.match(line.text) for pattern in _HEADING_PATTERNS)
    ):
        return min(fallback_level, 6)
    return None


def _list_item(text: str) -> Optional[tuple[str, str]]:
    value = text.strip()
    if not value:
        return None
    if value[0] in _BULLET_CHARS:
        rest = value[1:].lstrip()
        if rest:
            return "-", rest
        return None
    match = re.match(r"^[-*]\s+(.+)$", value)
    if match:
        return "-", match.group(1).strip()
    match = re.match(r"^(\d{1,3})[.、)）]\s*(?!\d)(.+)$", value)
    if match:
        return f"{match.group(1)}.", match.group(2).strip()
    match = re.match(r"^[（(](\d{1,3})[)）]\s*(.+)$", value)
    if match:
        return f"{match.group(1)}.", match.group(2).strip()
    return None


def _starts_new_block(text: str) -> bool:
    value = text.strip()
    if not value:
        return False
    if re.match(r"^[①-⑳]", value):
        return True
    if re.match(r"^[（(]\d{1,3}[)）]", value):
        return True
    if re.match(r"^\d+(?:\.\d+)+", value):
        return True
    if re.match(r"^[一二三四五六七八九十百]+、", value):
        return True
    if len(value) <= 30 and value[-1] in "：:；;":
        return not any(mark in value[:-1] for mark in "。！？，,")
    return False


def _line_gap(page_lines: list[list[_Line]]) -> float:
    gaps: list[float] = []
    for lines in page_lines:
        ordered = sorted(lines, key=lambda line: line.top)
        for previous, current in zip(ordered, ordered[1:]):
            gap = current.top - previous.bottom
            if 0 < gap < 200:
                gaps.append(gap)
    if not gaps:
        return 0.0
    return statistics.median(gaps)




def _join_wrapped(left: str, right: str) -> str:
    if not left:
        return right
    if not right:
        return left
    if left.endswith("-") and len(left) > 1 and left[-2].isalpha() and right[0].isalpha():
        return left[:-1] + right
    if left[-1].isascii() and left[-1].isalnum() and right[0].isascii() and right[0].isalnum():
        return f"{left} {right}"
    return left + right


def _layout_table_text(rows: list[list[str]]) -> str:
    lines: list[str] = []
    for row in rows:
        cells: list[str] = []
        for cell in row:
            value = _short_cell(cell)
            if value:
                cells.append(value)
        if cells:
            lines.append(" ｜ ".join(cells))
    return "\n\n".join(lines)


def _short_cell(cell: str) -> str:
    lines = [line.strip() for line in cell.splitlines() if line.strip()]
    if not lines:
        return ""
    if len(lines) >= 3 and all(len(line) <= 2 for line in lines):
        return "".join(lines)
    return " / ".join(lines)


def _markdown_table(rows: list[list[str]]) -> str:
    if len(rows) < 2:
        return ""
    width = max(len(row) for row in rows)
    normalized = [
        [cell.replace("\n", " ").strip() for cell in row]
        + [""] * (width - len(row))
        for row in rows
    ]
    header = normalized[0]
    body = normalized[1:]
    if not any(header):
        return ""
    lines = [
        "| " + " | ".join(_escape_cell(cell) for cell in header) + " |",
        "| " + " | ".join("---" for _ in range(width)) + " |",
    ]
    lines.extend(
        "| " + " | ".join(_escape_cell(cell) for cell in row) + " |"
        for row in body
    )
    return "\n".join(lines)


def _escape_cell(text: str) -> str:
    return text.replace("\\", "\\\\").replace("|", "\\|")


def _dominant_size(chars: list[dict]) -> float:
    if not chars:
        return 0.0
    counts: Counter[float] = Counter()
    for char in chars:
        size = char.get("size")
        if isinstance(size, (int, float)):
            counts[round(float(size), 1)] += 1
    if not counts:
        return 0.0
    return counts.most_common(1)[0][0]


def _is_bold(chars: list[dict]) -> bool:
    if not chars:
        return False
    marked = 0
    for char in chars:
        font = str(char.get("fontname") or "")
        if _BOLD_FONT_HINT.search(font):
            marked += 1
    return marked / len(chars) >= 0.7


def _line_in_bbox(line: _Line, bbox: tuple[float, float, float, float]) -> bool:
    x0, top, x1, bottom = bbox
    return line.x0 < x1 and line.x1 > x0 and line.top < bottom and line.bottom > top


def _normalize_text(text: str) -> str:
    value = text.replace("\u00a0", " ").replace("\u3000", " ")
    value = re.sub(r"[ \t]+", " ", value)
    value = re.sub(f"(?<=[{_CJK}]) (?=[{_CJK}])", "", value)
    value = re.sub(f" (?=[{_CN_PUNCT}])", "", value)
    value = re.sub(f"(?<=[{_CN_PUNCT}]) ", "", value)
    return value.strip()


def _normalize_cell(text: object) -> str:
    if text is None:
        return ""
    value = str(text).replace("\r\n", "\n").replace("\r", "\n")
    lines = [_normalize_text(line) for line in value.split("\n")]
    return "\n".join(line for line in lines if line).strip()
