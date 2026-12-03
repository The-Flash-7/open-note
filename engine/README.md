# OpenNote Local Engine

A small, typed local service for the OpenNote Agent Harness. It owns only
ML/parsing work; all agent orchestration lives in Dart.

```bash
python3 -m venv .venv && . .venv/bin/activate
pip install -r requirements.txt
python main.py --port 8765 --token dev-token --model-dir /path/to/embedding-model
```

Endpoints (except `/health`) require `Authorization: Bearer <token>`:

- `GET /health`
- `GET /v1/models`
- `POST /v1/embed` `{texts: string[], model?: string}`
- `POST /v1/rerank` `{query: string, documents: string[], top_k?: number}`
- `POST /v1/parse` `{path?: string, base64?: string, filename?: string, mime?: string}`
