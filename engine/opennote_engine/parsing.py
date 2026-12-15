# Copyright (c) 2026 litongshuai
# SPDX-License-Identifier: Apache-2.0
from __future__ import annotations

import os
from html.parser import HTMLParser
from typing import Optional


class _HtmlText(HTMLParser):
    def __init__(self) -> None:
        super().__init__()
        self.parts: list[str] = []
        self._skip = 0

    def handle_starttag(self, tag: str, attrs) -> None:
        if tag in {"script", "style", "noscript"}:
            self._skip += 1
        if tag in {"p", "br", "div", "li", "h1", "h2", "h3", "h4"}:
            self.parts.append("\n")

    def handle_endtag(self, tag: str) -> None:
        if tag in {"script", "style", "noscript"} and self._skip:
            self._skip -= 1

    def handle_data(self, data: str) -> None:
        if not self._skip and data.strip():
            self.parts.append(data.strip() + " ")

    def text(self) -> str:
        lines = [" ".join(line.split()) for line in "".join(self.parts).split("\n")]
        return "\n".join(line for line in lines if line)


def parse_bytes(data: bytes, filename: str, mime: str = "") -> dict:
    lower = filename.lower()
    if lower.endswith(".pdf") or mime == "application/pdf":
        return _parse_pdf(data)
    if lower.endswith(".docx") or "wordprocessingml" in mime:
        return _parse_docx(data)
    if lower.endswith(".pptx") or "presentationml" in mime:
        return _parse_pptx(data)
    if lower.endswith((".html", ".htm")) or "html" in mime:
        return _parse_html(data)
    text = data.decode("utf-8", errors="replace")
    return {"text": text, "markdown": text, "pages": 1, "metadata": {"type": "text"}}


def parse_path(path: str, allowed_root: Optional[str] = None) -> dict:
    if allowed_root:
        resolved = os.path.realpath(path)
        if not resolved.startswith(os.path.realpath(allowed_root)):
            raise PermissionError("path is outside the allowed root")
    name = os.path.basename(path)
    with open(path, "rb") as handle:
        return parse_bytes(handle.read(), name, "")


def _parse_pdf(data: bytes) -> dict:
    import io
    import logging

    from .pdf_markdown import pdf_to_markdown

    try:
        result = pdf_to_markdown(data)
        if result.markdown.strip():
            return {
                "text": result.markdown,
                "markdown": result.markdown,
                "pages": result.pages,
                "metadata": {"type": "pdf", "layout": "structured"},
            }
    except Exception as error:  # pragma: no cover - exercised with real PDFs
        logging.getLogger(__name__).warning(
            "Structured PDF extraction failed, falling back to pypdf: %s", error
        )

    from pypdf import PdfReader

    reader = PdfReader(io.BytesIO(data))
    pages = []
    for page in reader.pages:
        pages.append(page.extract_text() or "")
    text = "\n\n".join(pages)
    return {
        "text": text,
        "markdown": text,
        "pages": len(pages),
        "metadata": {"type": "pdf", "layout": "plain"},
    }



def _parse_docx(data: bytes) -> dict:
    import io

    from docx import Document

    document = Document(io.BytesIO(data))
    lines = [paragraph.text for paragraph in document.paragraphs if paragraph.text.strip()]
    text = "\n\n".join(lines)
    return {
        "text": text,
        "markdown": text,
        "pages": 1,
        "metadata": {"type": "docx", "paragraphs": len(lines)},
    }


def _parse_pptx(data: bytes) -> dict:
    import io

    from pptx import Presentation

    presentation = Presentation(io.BytesIO(data))
    slides = []
    for slide in presentation.slides:
        parts = []
        for shape in slide.shapes:
            if hasattr(shape, "text") and shape.text.strip():
                parts.append(shape.text.strip())
        slides.append("\n".join(parts))
    text = "\n\n".join(slides)
    return {
        "text": text,
        "markdown": text,
        "pages": len(slides),
        "metadata": {"type": "pptx", "slides": len(slides)},
    }


def _parse_html(data: bytes) -> dict:
    parser = _HtmlText()
    parser.feed(data.decode("utf-8", errors="replace"))
    text = parser.text()
    return {"text": text, "markdown": text, "pages": 1, "metadata": {"type": "html"}}
