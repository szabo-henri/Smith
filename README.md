# JARVIS

A personal AI assistant that runs entirely on my own machine. It chats by text
or voice through a local [Ollama](https://ollama.com) model, can read and
organise files in folders I allow, and builds a small knowledge graph from past
conversations. The assistant is called **Nemo**.

Personal project, work in progress. The interface and most documentation are in French.

## Features

- **Streaming chat** with two local models, a fast one and a deeper one. It may suggest switching, but never switches on its own.
- **File actions** through a fixed list of functions: list, read, search, move, rename.
- **Voice**: speech to text with faster-whisper, spoken replies with XTTS-v2.
- **Memory**: entities and relations extracted on demand, shown as a graph. Not yet used to answer in the chat.

## Security model

The language model is treated as untrusted input.

- No shell and no `eval`: it can only call the functions listed in `actions/registry.py`.
- Paths are resolved, symlinks included, and must stay inside the allowed folders (`~/Documents/Smith` by default).
- Reading a new folder needs your approval. Every move or rename needs its own, with a stronger warning for files you marked as protected.
- Actions requested by the model are written to an audit log.
- The API listens on `127.0.0.1` and refuses requests coming from web pages (see `security.py`).

Limit: other programs running under your account can still reach the API.

## Stack

Python, FastAPI, WebSockets, SQLite, ChromaDB, Flutter (Linux desktop).

## Getting started

You need [uv](https://docs.astral.sh/uv/), Flutter, Ollama with the two models
listed in `llm/models_registry.py`, and an NVIDIA GPU for voice.

```bash
# backend
cd backend
uv sync
uv run uvicorn jarvis_backend.main:app

# app, in a second terminal
cd frontend
flutter run -d linux
```

## Tests

```bash
cd backend && uv run pytest
cd frontend && flutter test
```

The voice model XTTS-v2 is under the non-commercial [Coqui Public Model License](https://coqui.ai/cpml).

Built with the help of Claude Code. More detail in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) (French).
