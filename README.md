# JARVIS

A local-first, security-first personal AI assistant: a Python/FastAPI backend
talking to a local Ollama LLM, with a Flutter desktop UI for text and voice
chat. See `docs/ARCHITECTURE.md` for the full design and security model.

## Backend

```bash
cd backend
uv sync
uv run uvicorn jarvis_backend.main:app --reload
```

## Frontend

```bash
cd frontend
flutter run -d linux
```
