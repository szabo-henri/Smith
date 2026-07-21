# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this project is

**JARVIS** is a local-first, security-first personal AI assistant: a Python/FastAPI backend talking to a local Ollama LLM over a streaming WebSocket, with a Flutter desktop (Linux) UI. It replaces an earlier abandoned project called `smith_assistant`, and is unrelated to the author's other project "Smith" (a hand-tracking window manager) — the shared repo name is a coincidence.

Full vision, planned stack, and phase breakdown live in `docs/ARCHITECTURE.md`; `docs/CONTEXT_PROMPT.md` is a paste-in summary for starting new chats about the project. Read `docs/ARCHITECTURE.md` before making architectural decisions — the security model in particular (below) is treated as non-negotiable there.

**Status**: Phase 0 (foundations) is done and Phase 1 (conversational core) is underway — chat streaming and manual/suggested multi-model routing work end-to-end. `actions/`, `memory/`, and `audio/` in the backend are still empty placeholder packages for Phases 2–4.

## Commands

Backend (from `backend/`):
```bash
uv sync                                                # install deps
uv run uvicorn jarvis_backend.main:app --reload        # run dev server (http://127.0.0.1:8000)
uv run pytest                                          # run all tests
uv run pytest tests/llm/test_suggestion.py -v          # run one test file
uv run pytest tests/test_health.py::test_health        # run a single test
```
Requires a local Ollama instance serving the models in `llm/models_registry.py` (`qwen2.5-coder:14b`, `qwen3-coder:30b`) for `/ws/chat` to work end-to-end; `/health` and the test suite don't need it.

Frontend (from `frontend/`):
```bash
flutter pub get
flutter run -d linux
flutter analyze
flutter test                                            # run all tests
flutter test --plain-name "renders the chat screen"     # run a single test by name
```

## Architecture

### WebSocket protocol (`backend/src/jarvis_backend/api/websocket.py` ↔ `frontend/lib/core/websocket_client.dart`)

This is the core contract between the two halves of the app — changing it means updating both sides in lockstep.

Client → server, one JSON object per turn:
- `{"message": str, "model": "fast" | "deep"}` — a new user message.
- `{"type": "confirm", "model": "fast" | "deep"}` — answers a pending suggestion (see below).

Server → client, a sequence of JSON frames per turn:
- `{"type": "token", "content": str}` — one streamed chunk of the reply, repeated.
- `{"type": "suggestion", "suggested_model": "deep", "reason": str}` — sent *before* any generation happens, only if the user is on `"fast"` and `should_suggest_deep_model()` fires on their message. The server then blocks on `websocket.receive_json()` waiting for a `confirm` frame before calling Ollama at all, so no tokens/time are wasted generating with the small model if the user switches.
- `{"type": "done"}` — end of turn.

**The model switch is always client-initiated.** The backend only ever suggests via the `suggestion` frame; it never changes which model it uses without an explicit `confirm` from the client.

### Model routing (`backend/src/jarvis_backend/llm/`)

- `models_registry.py` — `AVAILABLE_MODELS` maps the wire-level keys `"fast"`/`"deep"` to Ollama tags + display metadata; `DEFAULT_MODEL = "fast"`. This is the single source of truth for which Ollama models exist — update it (and the Flutter-side mirror below) if the local model lineup changes.
- `suggestion.py` — `should_suggest_deep_model(message)` is a pure regex/keyword heuristic (no LLM call) over French deep-dive phrasing ("approfondis", "creuse", "en détail", "en profondeur", etc.). It only looks at the *current* message text, which is what makes suggesting before generation possible.
- `ollama_client.py` — `stream_chat(messages, model)` streams from Ollama's `/api/chat`; `model` is always resolved by the caller via the registry, there's no config-level default model anymore.

The Dart side mirrors this in `frontend/lib/models/model_key.dart` (`ModelKey.fast` / `ModelKey.deep`, with `wireValue` matching the registry keys exactly).

### Frontend state (`frontend/lib/screens/chat_screen.dart`)

`ChatScreen` is a single `StatefulWidget` (no external state management by design — revisit only if the screen keeps growing). Key pieces:
- `WebSocketClient.events` is a broadcast `Stream<ChatEvent>` where `ChatEvent` is a sealed class (`TokenEvent` / `SuggestionEvent` / `DoneEvent`) — event handling in `_handleEvent` is an exhaustive `switch`.
- `_selectedModel` is the default for the *next* message the user sends (set via `ModelSelector`, sticky until changed); `_activeGenerationModel` is what's actually generating the *in-flight* reply. They diverge when a suggestion is accepted mid-turn — that's why they're separate fields.
- The assistant message bubble is **not** pre-created when a message is sent; it's created lazily on the first `TokenEvent`, because a turn may pause on a `SuggestionEvent` first and no reply exists yet at send time.
- `SuggestionCard`'s accept/dismiss actions both call `WebSocketClient.confirmModel(...)` to unblock the paused server-side turn — accept also updates `_selectedModel` so the switch sticks for future messages; dismiss does not.

### Backend module layout (`backend/src/jarvis_backend/`)

`main.py` mounts `api/routes.py` (`/health`) and `api/websocket.py` (`/ws/chat`) onto the FastAPI app. `config.py` uses `pydantic-settings` for `host`/`port`/`ollama_url`/`whitelisted_folders` (env-prefixed `JARVIS_`, `.env`-loadable). `actions/`, `memory/`, `audio/` are intentionally-empty packages reserved for Phases 2–4 — don't build into them until those phases start.

## Non-negotiable security model

Core design constraint for the whole project (see `docs/ARCHITECTURE.md` §4 for the full rationale) — should drive any implementation decisions, not just the parts already built:

- **The LLM never generates arbitrary shell commands that get executed as-is.** All actions go through a whitelist of predefined functions (function calling) — no free `exec()`.
- Every action has one of three risk levels: **Auto** (read-only) → immediate; **Simple confirmation** (move/rename a file, open an app) → click/verbal confirm; **Strict confirmation** (delete, run an unknown script, modify system files) → explicit detailed confirmation, deletions go to trash, never permanent.
- **Filesystem sandboxing**: restricted to a whitelist of folders — never full `/`, never `/etc`, `/root`, system config.
- **Audit logs**: every action, including reads, logged with timestamp and the LLM's stated reason.
- **No uncontrolled outbound network access**: web access restricted to a domain whitelist, no arbitrary LLM-generated HTTP requests.
- Internet access and program execution are features for *after* the security/sandboxing foundation is solid, not built in parallel with it.

## Development phases

0. **Foundations** (done) — project structure, FastAPI + WebSocket, minimal Ollama chat.
1. **Conversational core** (in progress) — streaming chat UI, manual/suggested model routing (done); short-term session memory still open.
2. **Security & actions** — whitelisted action catalog (read-only file actions first), confirmation system, audit logs.
3. **Long-term memory** — ChromaDB + SQLite, RAG for cross-session recall.
4. **Voice** — Whisper STT, Piper/XTTS TTS.
5. **Extended actions** — file move/organize, launching programs, whitelisted internet access.
6. **Automation** — scheduled/event-triggered tasks.
