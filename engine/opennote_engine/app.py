# Copyright (c) 2026 litongshuai
# SPDX-License-Identifier: MIT OR Apache-2.0
from __future__ import annotations

import base64
import os
import time
import uuid
from typing import List, Optional

from fastapi import FastAPI, Header, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field

from . import __version__
from .embeddings import EmbeddingEngine, EmbeddingUnavailable
from .parsing import parse_bytes, parse_path
from .rerank import bm25_scores


class EmbedRequest(BaseModel):
    texts: List[str] = Field(default_factory=list)
    model: Optional[str] = None


class EmbedResponse(BaseModel):
    embeddings: List[List[float]]
    dimensions: int
    model: str
    elapsed_ms: float


class RerankRequest(BaseModel):
    query: str
    documents: List[str] = Field(default_factory=list)
    top_k: Optional[int] = None


class RerankResponse(BaseModel):
    order: List[int]
    scores: List[float]


class ParseRequest(BaseModel):
    path: Optional[str] = None
    base64: Optional[str] = None
    filename: Optional[str] = None
    mime: Optional[str] = None


def create_app(token: str = "", data_dir: Optional[str] = None, model_dir: Optional[str] = None) -> FastAPI:
    app = FastAPI(title="OpenNote Engine", version=__version__)
    engine = EmbeddingEngine(model_dir)
    started = time.time()

    app.add_middleware(
        CORSMiddleware,
        allow_origins=["http://127.0.0.1", "http://localhost"],
        allow_methods=["GET", "POST"],
        allow_headers=["Authorization", "Content-Type", "X-Request-Id"],
    )

    @app.middleware("http")
    async def auth_and_request_id(request: Request, call_next):
        request_id = request.headers.get("x-request-id") or uuid.uuid4().hex
        if request.url.path != "/health" and token:
            header = request.headers.get("authorization", "")
            if not header.startswith("Bearer ") or header[7:] != token:
                return _json_error(401, "unauthorized", "invalid engine token", request_id)
        response = await call_next(request)
        response.headers["X-Request-Id"] = request_id
        return response

    def _json_error(status: int, code: str, message: str, request_id: str):
        from fastapi.responses import JSONResponse

        return JSONResponse(
            status_code=status,
            content={"error": {"code": code, "message": message, "requestId": request_id}},
        )

    @app.get("/health")
    def health():
        return {
            "ok": True,
            "version": __version__,
            "uptimeSeconds": round(time.time() - started, 2),
            "modelLoaded": engine.loaded,
            "model": engine.info(),
        }

    @app.get("/v1/models")
    def models():
        return engine.info()

    @app.post("/v1/embed", response_model=EmbedResponse)
    def embed(payload: EmbedRequest):
        if not payload.texts:
            raise HTTPException(status_code=400, detail="texts must not be empty")
        if len(payload.texts) > 128:
            raise HTTPException(status_code=400, detail="at most 128 texts per batch")
        begin = time.perf_counter()
        try:
            vectors = engine.embed(payload.texts)
        except EmbeddingUnavailable as error:
            raise HTTPException(status_code=503, detail=str(error)) from error
        return EmbedResponse(
            embeddings=vectors,
            dimensions=engine.dimensions or 0,
            model=payload.model or engine.model_name,
            elapsed_ms=round((time.perf_counter() - begin) * 1000, 1),
        )

    @app.post("/v1/rerank", response_model=RerankResponse)
    def rerank(payload: RerankRequest):
        scores = bm25_scores(payload.query, payload.documents)
        order = sorted(range(len(scores)), key=lambda i: scores[i], reverse=True)
        if payload.top_k:
            order = order[: payload.top_k]
        return RerankResponse(order=order, scores=scores)

    @app.post("/v1/parse")
    def parse(payload: ParseRequest):
        try:
            if payload.path:
                return parse_path(payload.path, allowed_root=data_dir)
            if payload.base64:
                data = base64.b64decode(payload.base64, validate=True)
                return parse_bytes(data, payload.filename or "document.txt", payload.mime or "")
            raise HTTPException(status_code=400, detail="path or base64 is required")
        except PermissionError as error:
            raise HTTPException(status_code=403, detail=str(error)) from error
        except Exception as error:
            raise HTTPException(status_code=422, detail=f"parse failed: {error}") from error

    return app
