# Copyright (c) 2026 litongshuai
# SPDX-License-Identifier: MIT OR Apache-2.0
from __future__ import annotations

import os
import threading
from typing import Iterable, List, Optional

import numpy as np


class EmbeddingUnavailable(RuntimeError):
    """Raised when the ONNX model or runtime is not installed."""


class EmbeddingEngine:
    MODEL_FILES = ("model_fp16.onnx", "model_quantized.onnx", "model_q4.onnx", "model.onnx")

    def __init__(self, model_dir: Optional[str]) -> None:
        self.model_dir = model_dir
        self.session = None
        self.tokenizer = None
        self.dimensions: Optional[int] = None
        self.model_name = "embeddinggemma-300m"
        self._lock = threading.Lock()

    @property
    def loaded(self) -> bool:
        return self.session is not None and self.tokenizer is not None

    def load(self) -> bool:
        with self._lock:
            if self.loaded:
                return True
            if not self.model_dir:
                raise EmbeddingUnavailable("model directory not configured")
            model_file = self._find_model()
            tokenizer_file = self._find_tokenizer()
            if not model_file or not tokenizer_file:
                raise EmbeddingUnavailable("ONNX model or tokenizer.json not found")
            try:
                import onnxruntime as ort
                from tokenizers import Tokenizer
            except ImportError as error:
                raise EmbeddingUnavailable(f"embedding dependencies missing: {error}") from error
            providers = ["CPUExecutionProvider"]
            available = ort.get_available_providers()
            if "CoreMLExecutionProvider" in available:
                providers.insert(0, "CoreMLExecutionProvider")
            self.session = ort.InferenceSession(model_file, providers=providers)
            self.tokenizer = Tokenizer.from_file(tokenizer_file)
            self.tokenizer.enable_truncation(max_length=512)
            self.tokenizer.enable_padding(pad_id=0, pad_token="[PAD]")
            self.dimensions = int(self.session.get_outputs()[0].shape[-1])
            return True

    def _find_model(self) -> Optional[str]:
        if not self.model_dir:
            return None
        for name in self.MODEL_FILES:
            path = os.path.join(self.model_dir, name)
            if os.path.exists(path):
                return path
        for root, _dirs, files in os.walk(self.model_dir):
            for name in self.MODEL_FILES:
                if name in files:
                    return os.path.join(root, name)
        return None

    def _find_tokenizer(self) -> Optional[str]:
        if not self.model_dir:
            return None
        candidates = [
            os.path.join(self.model_dir, "tokenizer.json"),
            os.path.join(os.path.dirname(self.model_dir), "tokenizer.json"),
        ]
        for path in candidates:
            if os.path.exists(path):
                return path
        return None

    def embed(self, texts: Iterable[str], batch_size: int = 16) -> List[List[float]]:
        if not self.loaded:
            self.load()
        assert self.session is not None and self.tokenizer is not None
        values = [text if text.strip() else " " for text in texts]
        output: List[List[float]] = []
        for start in range(0, len(values), batch_size):
            batch = values[start : start + batch_size]
            encoded = self.tokenizer.encode_batch(batch)
            input_ids = np.array([item.ids for item in encoded], dtype=np.int64)
            attention = np.array([item.attention_mask for item in encoded], dtype=np.int64)
            feeds = {"input_ids": input_ids, "attention_mask": attention}
            input_names = {item.name for item in self.session.get_inputs()}
            if "token_type_ids" in input_names:
                feeds["token_type_ids"] = np.zeros_like(input_ids)
            result = self.session.run(None, feeds)[0]
            mask = attention[:, :, None].astype(np.float32)
            summed = (result * mask).sum(axis=1)
            counts = np.clip(mask.sum(axis=1), 1e-9, None)
            pooled = summed / counts
            norms = np.linalg.norm(pooled, axis=1, keepdims=True)
            normalized = pooled / np.clip(norms, 1e-9, None)
            output.extend(normalized.tolist())
        return output

    def info(self) -> dict:
        return {
            "loaded": self.loaded,
            "model": self.model_name,
            "dimensions": self.dimensions,
            "modelDir": self.model_dir,
        }
