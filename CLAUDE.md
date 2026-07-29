# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this project is

**JARVIS** is a local-first, security-first personal AI assistant: a Python/FastAPI backend talking to a local Ollama LLM over a streaming WebSocket, with a Flutter desktop (Linux) UI. It replaces an earlier abandoned project called `smith_assistant`, and is unrelated to the author's other project "Smith" (a hand-tracking window manager) — the shared repo name is a coincidence.

Full vision, planned stack, and phase breakdown live in `docs/ARCHITECTURE.md`; `docs/CONTEXT_PROMPT.md` is a paste-in summary for starting new chats about the project. Read `docs/ARCHITECTURE.md` before making architectural decisions — the security model in particular (below) is treated as non-negotiable there.

**Status**: Phases 0–2 are done. Phase 3 (long-term memory) has its foundations built and validated — entity/relation extraction, storage, and a full-screen force-directed knowledge graph UI all work end-to-end — but recall isn't wired into live chat yet (`memory/query.py` is read-only retrieval groundwork, not yet called from the chat path). Phase 4 (voice) has STT done — `audio/stt.py` (faster-whisper, GPU) plus the `/ws/voice` endpoint and a working `[VOICE]` button in the Flutter UI — but TTS hasn't started.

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

### Actions & consent (`backend/src/jarvis_backend/actions/`)

Read-only filesystem actions only so far: `list_directory`, `read_file`, `search_files` (`filesystem.py`), sandboxed to `whitelisted_folders` (default `~/Documents/Smith`) via `sandbox.py`, which resolves and validates every path — never trusts a raw one. `registry.py` is the only place a model's function-call name turns into an actual call (`ACTIONS` dispatch dict plus the Ollama `tools` schema) — no `eval`/`exec` anywhere. `consent.py` tracks per-session, per-folder accept/deny state: the first request to a new folder blocks on a UI prompt; a refusal only blocks that turn, a fresh request re-prompts. Every action — including reads, refusals, and out-of-sandbox attempts — is logged to `jarvis_audit.db` via `audit.py`.

`qwen2.5-coder:14b` never returns a structured `message.tool_calls` from Ollama — it streams the call as raw JSON text in `message.content` (sometimes wrapped in a markdown code fence), a known Ollama-ecosystem limitation, not a bug in this codebase. `websocket.py` detects and parses this degraded form. `tools` is omitted from the payload after a tool call has already happened *within the same reply round* (otherwise the model just re-emits the same call in a loop), but is still sent fresh on every new conversation turn.

### Memory & knowledge graph (`backend/src/jarvis_backend/memory/` + `frontend/lib/screens/knowledge_graph_screen.dart`)

`models.py` defines the schema (`entities`/`relations`/`entity_history`/`extraction_runs`/`conversations`, in `jarvis_memory.db`) — updates never silently overwrite, they append to `entity_history`. Conversations are recorded fire-and-forget from `websocket.py` (no added chat latency), only the final user-visible exchange, never intermediate tool-calling rounds. `extraction.py` is a manually-triggered (`POST /memory/extract`) batch job: one structured-output Ollama call per unprocessed conversation, using a heavily-tuned system prompt (exhaustiveness, granularity, few-shot, mandatory entity anchoring, plus an explicit carve-out so a plain filesystem *consultation* doesn't turn into a "dossier"/"fichier" entity). `vector_store.py` embeds entities into ChromaDB; `query.py` is read-only semantic retrieval over that store — built, but **not yet called from the live chat path**, so nothing from long-term memory currently informs an in-progress conversation.

The frontend's `KnowledgeGraphScreen` renders the graph full-screen via `graphview`'s force-directed layout inside an `InteractiveViewer`: node size/color driven by degree and type, "dossier"/"fichier" entities visually demoted (smaller, desaturated) as structural byproducts rather than personal knowledge, edges clipped to the actual node circle via a custom `EdgeRenderer` (graphview's own clips to the node's rectangular layout box, not its visible circle), and node labels rendered in a separate screen-anchored overlay — not inside the transformed graph content — so they stay a constant, legible size regardless of zoom instead of scaling with it.

### Voice / STT (`backend/src/jarvis_backend/audio/stt.py` + `api/voice.py` ↔ `frontend/lib/core/voice_recorder.dart`, `widgets/voice_button.dart`)

STT only — no TTS yet. `audio/stt.py` lazily loads a `faster-whisper` `WhisperModel` on first use (never at import time, so tests and dev-server reloads don't pay a GPU-load cost when voice isn't touched) using `config.py`'s `stt_model_size`/`stt_device`/`stt_compute_type`/`stt_language` (defaults: `"medium"`, `"cuda"`, `"float16"`, `"fr"` — tuned for the RTX 5080 laptop GPU this project targets; drop to `"small"` for lower latency/VRAM, bump to `"large-v3"` for accuracy). `transcribe_pcm16` converts raw little-endian PCM16 bytes to the normalized float32 waveform faster-whisper expects and returns one joined transcript string — there's no partial/incremental decoding.

`/ws/voice` is a separate endpoint from `/ws/chat`, not folded into it: one connection transcribes exactly one utterance. The client streams raw PCM16 mono 16kHz binary frames while recording, then sends `{"type": "stop"}` as a JSON text frame; the server buffers every binary frame, transcribes the whole thing in one batch call once `"stop"` arrives, and replies with exactly one `{"type": "transcript", "text": str}` or `{"type": "error", "message": str}` frame.

On the Flutter side, `VoiceRecorder` (using the `record` package's `AudioRecorder.startStream`) owns one start/stop cycle: `start()` opens the mic stream and a fresh `/ws/voice` connection, piping PCM chunks to it; `stop()` sends `{"type": "stop"}` and resolves with the transcript (or throws on a server error/dropped connection/30s timeout). `VoiceButton` (replacing the old permanently-disabled `[VOICE]` placeholder in `chat_input_bar.dart`) is a 3-state widget (idle / recording / transcribing) that owns a `VoiceRecorder` instance and hands the finished transcript to `ChatInputBar.onTranscript`, which `ChatScreen` wires to *append* to (never overwrite) whatever's already in the message text field — voice is an alternate way to compose a message, not a replacement for typing, and the turn is still sent the normal way once the user hits send/Enter.

### Backend module layout (`backend/src/jarvis_backend/`)

`main.py` mounts `api/routes.py` (`/health`), `api/websocket.py` (`/ws/chat`), `api/memory.py` (`/memory/*`), and `api/voice.py` (`/ws/voice`) onto the FastAPI app. `config.py` uses `pydantic-settings` for `host`/`port`/`ollama_url`/`whitelisted_folders`/`memory_db_path`/`extraction_model`/`stt_*` (env-prefixed `JARVIS_`, `.env`-loadable). `audio/` now holds `stt.py` (see above); TTS (Piper/XTTS) hasn't started.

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
1. **Conversational core** (done) — streaming chat UI, manual/suggested model routing, short-term session memory (conversation history).
2. **Security & actions** (done) — whitelisted read-only action catalog, per-session confirmation system, audit logs.
3. **Long-term memory** (foundations done, recall not yet wired in) — ChromaDB + SQLite, manual extraction, full-screen knowledge graph UI. RAG-based recall into live chat (`memory/query.py`) is built but not yet called from the conversation path.
4. **Voice** (STT done, TTS not started) — Whisper STT via `faster-whisper` (GPU), `/ws/voice` endpoint, working `[VOICE]` button in the Flutter UI. Piper/XTTS TTS still to do.
5. **Extended actions** — file move/organize, launching programs, whitelisted internet access.
6. **Automation** — scheduled/event-triggered tasks.
