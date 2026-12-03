# Copyright (c) 2026 litongshuai
# SPDX-License-Identifier: MIT OR Apache-2.0
from __future__ import annotations

import math
import re
from typing import List

_TOKEN = re.compile(r"[A-Za-z0-9_]+|[\u4e00-\u9fff]")


def _terms(text: str) -> List[str]:
    return [token.lower() for token in _TOKEN.findall(text)]


def bm25_scores(query: str, documents: List[str], k1: float = 1.5, b: float = 0.75) -> List[float]:
    """A lightweight lexical reranker; no external model required."""
    query_terms = _terms(query)
    if not query_terms or not documents:
        return [0.0 for _ in documents]
    tokenized = [_terms(document) for document in documents]
    lengths = [len(tokens) for tokens in tokenized]
    average = sum(lengths) / max(1, len(lengths))
    document_frequency = {}
    for term in set(query_terms):
        document_frequency[term] = sum(1 for tokens in tokenized if term in tokens)
    total = len(documents)
    scores = []
    for tokens, length in zip(tokenized, lengths):
        score = 0.0
        counts = {}
        for token in tokens:
            counts[token] = counts.get(token, 0) + 1
        for term in query_terms:
            frequency = counts.get(term, 0)
            if frequency == 0:
                continue
            df = document_frequency.get(term, 0)
            idf = math.log(1 + (total - df + 0.5) / (df + 0.5))
            denominator = frequency + k1 * (1 - b + b * length / max(1.0, average))
            score += idf * frequency * (k1 + 1) / denominator
        scores.append(score)
    return scores
