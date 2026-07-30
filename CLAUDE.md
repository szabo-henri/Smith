# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this project is

**JARVIS** is a local-first, security-first personal AI assistant: a Python/FastAPI backend talking to a local Ollama LLM over a streaming WebSocket, with a Flutter desktop (Linux) UI. It replaces an earlier abandoned project called `smith_assistant`, and is unrelated to the author's other project "Smith" (a hand-tracking window manager) — the shared repo name is a coincidence.

Full vision, planned stack, and phase breakdown live in `docs/ARCHITECTURE.md`; `docs/CONTEXT_PROMPT.md` is a paste-in summary for starting new chats about the project. Read `docs/ARCHITECTURE.md` before making architectural decisions — the security model in particular (below) is treated as non-negotiable there.

**Status**: Phases 0–2 are done. Phase 3 (long-term memory) has its foundations built and validated — entity/relation extraction, storage, and a full-screen force-directed knowledge graph UI all work end-to-end — but recall isn't wired into live chat yet (`memory/query.py` is read-only retrieval groundwork, not yet called from the chat path). Phase 4 (voice) is done for a single-turn shape: STT (`audio/stt.py`, faster-whisper/GPU, `/ws/voice`, the `[VOICE]` dictation button) and TTS (`audio/tts.py`, XTTS-v2/GPU, `/ws/tts`) are both wired end-to-end into a full spoken exchange via the `[PARLER]` button — record → transcribe → auto-send through the normal `/ws/chat` turn → hear the reply spoken aloud, then back to idle (not a continuous listen-loop).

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
- `_turnStateNotifier` (a `ValueNotifier<NemoOrbState>`, idle/thinking/responding — never `listening`) is `ChatScreen`'s live view of the current turn, recomputed by `_syncTurnState()` at every point where `_isStreaming`/`_voiceReplyPhase`/the last message could have changed it. It exists as a notifier rather than a `build()`-time getter specifically so `VoiceModeScreen` — a separately pushed full-screen route, not part of `ChatScreen`'s own widget subtree — can react to it.

### Actions & consent (`backend/src/jarvis_backend/actions/`)

Read-only filesystem actions only so far: `list_directory`, `read_file`, `search_files` (`filesystem.py`), sandboxed to `whitelisted_folders` (default `~/Documents/Smith`) via `sandbox.py`, which resolves and validates every path — never trusts a raw one. `registry.py` is the only place a model's function-call name turns into an actual call (`ACTIONS` dispatch dict plus the Ollama `tools` schema) — no `eval`/`exec` anywhere. `consent.py` tracks per-session, per-folder accept/deny state: the first request to a new folder blocks on a UI prompt; a refusal only blocks that turn, a fresh request re-prompts. Every action — including reads, refusals, and out-of-sandbox attempts — is logged to `jarvis_audit.db` via `audit.py`.

`qwen2.5-coder:14b` never returns a structured `message.tool_calls` from Ollama — it streams the call as raw JSON text in `message.content` (sometimes wrapped in a markdown code fence), a known Ollama-ecosystem limitation, not a bug in this codebase. `websocket.py` detects and parses this degraded form. `tools` is omitted from the payload after a tool call has already happened *within the same reply round* (otherwise the model just re-emits the same call in a loop), but is still sent fresh on every new conversation turn.

### Memory & knowledge graph (`backend/src/jarvis_backend/memory/` + `frontend/lib/screens/knowledge_graph_screen.dart`)

`models.py` defines the schema (`entities`/`relations`/`entity_history`/`extraction_runs`/`conversations`, in `jarvis_memory.db`) — updates never silently overwrite, they append to `entity_history`. Conversations are recorded fire-and-forget from `websocket.py` (no added chat latency), only the final user-visible exchange, never intermediate tool-calling rounds. `extraction.py` is a manually-triggered (`POST /memory/extract`) batch job: one structured-output Ollama call per unprocessed conversation, using a heavily-tuned system prompt (exhaustiveness, granularity, few-shot, mandatory entity anchoring, plus an explicit carve-out so a plain filesystem *consultation* doesn't turn into a "dossier"/"fichier" entity). `vector_store.py` embeds entities into ChromaDB; `query.py` is read-only semantic retrieval over that store — built, but **not yet called from the live chat path**, so nothing from long-term memory currently informs an in-progress conversation.

The frontend's `KnowledgeGraphScreen` renders the graph full-screen via `graphview`'s force-directed layout inside an `InteractiveViewer`: node size/color driven by degree and type, "dossier"/"fichier" entities visually demoted (smaller, desaturated) as structural byproducts rather than personal knowledge, edges clipped to the actual node circle via a custom `EdgeRenderer` (graphview's own clips to the node's rectangular layout box, not its visible circle), and node labels rendered in a separate screen-anchored overlay — not inside the transformed graph content — so they stay a constant, legible size regardless of zoom instead of scaling with it.

### Voice / STT (`backend/src/jarvis_backend/audio/stt.py` + `api/voice.py` ↔ `frontend/lib/core/voice_recorder.dart`, `widgets/voice_button.dart`)

`audio/stt.py` lazily loads a `faster-whisper` `WhisperModel` on first use (never at import time, so tests and dev-server reloads don't pay a GPU-load cost when voice isn't touched) using `config.py`'s `stt_model_size`/`stt_device`/`stt_compute_type`/`stt_language` (defaults: `"medium"`, `"cuda"`, `"float16"`, `"fr"` — tuned for the RTX 5080 laptop GPU this project targets; drop to `"small"` for lower latency/VRAM, bump to `"large-v3"` for accuracy). `transcribe_pcm16` converts raw little-endian PCM16 bytes to the normalized float32 waveform faster-whisper expects and returns one joined transcript string — there's no partial/incremental decoding. `_preload_cuda_libs` in the same file works around a real dlopen gotcha: ctranslate2 (faster-whisper's backend) `dlopen`s `libcublas.so.12`/`libcudnn*.so.9` by bare name at model-load time, but the `nvidia-cublas-cu12`/`nvidia-cudnn-cu12` pip wheels that ship those `.so` files install into venv site-packages, nowhere the system linker searches by default — and setting `os.environ["LD_LIBRARY_PATH"]` mid-process does **not** fix this (confirmed empirically: glibc parses that variable once at process startup, not per `dlopen`). The actual fix is preloading each `.so` by absolute path with `ctypes.CDLL(path, mode=RTLD_GLOBAL)`, located via `importlib.resources.files("nvidia.cublas"/"nvidia.cudnn")` (portable across venv/Python-version changes) — once a library is resident in the process, ctranslate2's later bare-name `dlopen` for the same file resolves against it immediately, no `LD_LIBRARY_PATH` needed in the launching shell at all.

`/ws/voice` is a separate endpoint from `/ws/chat`, not folded into it: one connection transcribes exactly one utterance. The client streams raw PCM16 mono 16kHz binary frames while recording, then sends `{"type": "stop"}` as a JSON text frame; the server buffers every binary frame, transcribes the whole thing in one batch call once `"stop"` arrives, and replies with exactly one `{"type": "transcript", "text": str}` or `{"type": "error", "message": str}` frame.

On the Flutter side, `VoiceRecorder` (using the `record` package's `AudioRecorder.startStream`) owns one start/stop cycle: `start()` opens the mic stream and a fresh `/ws/voice` connection, piping PCM chunks to it; `stop()` sends `{"type": "stop"}` and resolves with the transcript (or throws on a server error/dropped connection/30s timeout). `VoiceButton` is a 3-state widget (idle / recording / transcribing) that owns a `VoiceRecorder` instance and hands the finished transcript to `ChatInputBar.onTranscript`, which `ChatScreen` wires to *append* to (never overwrite) whatever's already in the message text field — voice is an alternate way to compose a message, not a replacement for typing; the turn is still sent the normal way once the user hits send/Enter. This button is untouched by the full voice-conversation mode below — dictation-only voice input keeps working exactly as before.

### Voice / TTS + full conversation mode (`backend/src/jarvis_backend/audio/tts.py` + `api/tts.py` ↔ `frontend/lib/core/tts_client.dart`, `screens/voice_mode_screen.dart`, `widgets/nemo_sphere.dart`)

`audio/tts.py` lazily loads XTTS-v2 (`coqui-tts`, the actively-maintained fork — the original `TTS` PyPI package requires Python `<3.12`, incompatible with this project) via `TTS("tts_models/multilingual/multi-dataset/xtts_v2").to(settings.tts_device)`. `synthesize(text)` is one batch `model.tts(...)` call (not XTTS's lower-level incremental `inference_stream` API — simpler/more reliable, traded for a latency win judged not worth the extra surface area for this pass), converted to PCM16 via `waveform_to_pcm16`. Voice is one of XTTS-v2's ~58 built-in speaker latents (`config.py`'s `tts_speaker`, default `"Damien Black"` — male, chosen over the original default `"Claribel Dervla"` (female); "Damien" is itself a French first name) — no cloning/reference audio. Setting `COQUI_TOS_AGREED=1` (in `audio/tts.py`, before the model ever downloads) is required for a non-interactive server process: without it, first download blocks on an `input()` prompt to accept Coqui's CPML license (non-commercial) — acceptable for JARVIS's personal use, but a real license term worth knowing about (https://coqui.ai/cpml).

**A real dependency landmine, worth knowing before touching these deps again**: plain PyPI's default `torch` wheel now bundles CUDA 13 (`nvidia-cudnn-cu13` etc.), which collides on-disk with `nvidia-cudnn-cu12`/`nvidia-cublas-cu12` (faster-whisper's CUDA line, see above) — both package families install into the *same* `nvidia/cudnn/lib/`, `nvidia/cublas/lib/` namespace paths, and whichever installs second silently overwrites only the files it ships, producing a hybrid install with mismatched sub-library versions (this actually happened; surfaced as `CUDNN_STATUS_SUBLIBRARY_VERSION_MISMATCH` at XTTS inference time, in a completely fresh, code-free repro). Fixed in `pyproject.toml` via `[tool.uv.sources]`/`[[tool.uv.index]]` pinning `torch`/`torchaudio` to a `cu128` build from PyTorch's own index (`download.pytorch.org/whl/cu128`) — cu128 specifically, not an older cu12x, because RTX 50-series (Blackwell, compute capability 12.0) needs it. `nvidia-cublas-cu12`/`nvidia-cudnn-cu12` are listed as direct dependencies with **no version floor** — ctranslate2 itself doesn't declare either as a pip dependency (confirmed via its metadata), so torch's own exact transitive pin is left to win rather than conflicting with a stale floor from a previous install.

`/ws/tts` mirrors `/ws/voice`'s one-shot-per-connection shape for the opposite direction: client sends one `{"text": str}` frame, server synthesizes (one batch call) and streams the PCM16 result back as chunked binary frames (`_CHUNK_BYTES`, wire-transport chunking only — generation itself isn't incremental) followed by `{"type": "done"}`, or `{"type": "error", "message": str}` on failure.

On the Flutter side, `TtsClient.synthesize(text)` buffers the streamed PCM16 chunks and wraps them in a minimal 44-byte WAV header (`audioplayers`' `BytesSource` writes bytes to a temp file transparently on Linux before handing them to GStreamer, which needs a well-formed container to sniff — confirmed via the package's own source) before handing the result to `AudioPlayer.play(BytesSource(...))`.

`[PARLER]` (`widgets/conversation_button.dart`) is now just a launcher — tapping it pushes `VoiceModeScreen` (`fullscreenDialog: true`), a dedicated full-screen experience (à la ChatGPT's voice mode) rather than a small in-bar indicator; it stays open across as many spoken exchanges as the user wants, closed only by its own explicit `[FERMER]` button, never automatically once an exchange finishes. `VoiceModeScreen` owns its own `VoiceRecorder` and tap-to-talk cycle (record → transcribe → hand the text to `ChatScreen.onTranscript`), reusing the exact same `/ws/chat` turn machinery as typed messages (model routing, tool calls, consent prompts all still apply) via `ChatScreen._handleConversationTranscript` — it doesn't reinvent any of that. `ChatScreen._voiceReplyPhase` (`waitingReply` → `speaking` → `null`, private to chat_screen.dart) is the bridge: set the moment the transcript auto-sends, read back on `DoneEvent` to trigger `_speakLastReply()` (synthesize + play the just-completed assistant turn), and folded into `_turnStateNotifier` (see above) so `VoiceModeScreen` can reflect it. That screen combines this remote turn state with its own *local* recording/transcribing sub-state (never visible to `ChatScreen`, which has no reason to know whether the mic happens to be open) to pick what the mascot shows — local state always wins, e.g. the instant the user starts talking again the sphere must show "listening" regardless of what the remote state says. Single-turn by design per press-to-talk (record → transcribe → send → hear the reply → back to an idle *within the screen*, ready for another tap), not a continuous listen-loop — that would need echo cancellation and voice-activity endpointing that weren't worth building for a first pass. `VoiceButton`'s `[VOICE]` (plain dictation into the text field) is untouched by any of this.

`NemoSphere` (`widgets/nemo_sphere.dart`) is the mascot itself — a `CustomPainter` particle sphere, not a flat ring/gradient disc, and not present anywhere outside `VoiceModeScreen` (the previous small header-orb version was judged to not give the mascot enough presence, hence this full-screen redesign). Its `NemoOrbState` enum (idle/listening/thinking/responding — kept from the original header-orb design) drives both a distinct rotation speed and a distinct breathing/pulse per state (`thinking` is rotation-only, deliberately, so it doesn't read as "getting louder" the way the pulse-based states do); both are driven by *accumulated* angle/phase advanced each frame by that state's speed, not recomputed from absolute elapsed time — the latter would jump discontinuously the instant the state (and so the speed) changes.

The point cloud (`_generateParticleCloud`, ~14,600 particles) went through two designs — the first (ambient layer + isolated cluster blobs) read as patchy/lumpy rather than a coherent glowing sphere, and was replaced with a genuinely volumetric one: particles fill the sphere's *volume*, not just its surface. Each gets a random direction plus a radius biased toward the center via `r = u ^ 0.65` (`u` uniform in `[0, 1]`; a handful of exponents were simulated standalone — projecting particle counts into radial bins and computing density per unit area — to find one with a smooth falloff and no visible cliff between the core and the body). Projected orthographically (`screen = center + (x, y) * r * sphereRadius`), small-`r` particles land near the center regardless of direction and large-`r` particles reach toward the rim — stacked across thousands of particles that alone produces the bright-core-to-sparse-edge radial gradient, no per-particle depth trickery needed. A dedicated Fibonacci-lattice shell pinned to `r ∈ [0.94, 1.0]` (`_generateRimGuarantee`) sits on top, guaranteeing the silhouette itself is always a complete, gap-free circle — something random sampling alone can't promise, since it can always leave an unlucky empty patch right at the boundary.

Color (blended toward white for a near-white core, per `_bandColor`), brightness, and dot size are all derived from radius and looked up per **radial band** (`_radialBands = 22`), not per particle and not per frame — a particle's band index is fixed at generation time; only rotation ever touches its `(x, y, z)`. That's what makes batched rendering possible: every particle sharing a band is drawn together via one `canvas.drawPoints` call (a glow pass plus a sharp core pass), so draw-call count depends on the band count, never the particle count — a couple dozen `drawPoints` calls regardless of whether the cloud has 1,000 or 15,000 particles. A standalone Dart benchmark (rotation + per-particle bucket assignment, the only real per-frame cost) measured ~0.3ms/frame for the full particle count — under 2% of the 16.7ms/frame budget at 60fps.

The color/blur tuning went through a revision too, driven by `flutter test`-based golden-image renders of all four states at each step (a one-off visual verification aid — never committed, no permanent golden test exists in the repo). First pass reused `AppTheme`'s colors and leaned on a big soft blurred backdrop circle (`MaskFilter.blur` sigma 30) for the "glow" — both were wrong calls: AppTheme's palette is *deliberately* muted for the rest of the UI (buttons/text), which read as dull/grey for a mascot that's supposed to look vividly alive regardless of contrast tuning; and the wide backdrop blur physically spread past the particle boundary, dissolving the sphere's own silhouette into the background rather than looking like a crisp round object. Fixed by: a small dedicated saturated palette living in `nemo_sphere.dart` itself (`_idleColor`/`_listeningColor`/`_thinkingColor`/`_respondingColor` — vivid cyan/red/amber/green, explicitly *not* AppTheme's), dropping the backdrop circle entirely, sharply shrinking the per-particle glow pass (was 2.8x width / blur-sigma 2.4, now 1.5x / sigma 0.7 — small enough that individual particles read as distinct points, with the unblurred core pass carrying most of the visible texture), and an explicit unblurred stroke circle drawn at `sphereRadius` after all particles — since particle density legitimately (and intentionally) thins toward the edge, the silhouette's crispness can't be left to particle coverage alone, or it fades exactly the way the backdrop blur did.

Rendering thousands of particles via one `canvas.drawCircle`/frame each would be the obvious approach and the wrong one performance-wise; instead, particles are bucketed each frame into ~12 discretized brightness/size levels and each bucket is drawn in one `canvas.drawPoints` batch call (glow pass with a blur `MaskFilter` underneath, sharp core pass on top) — a couple dozen batched draw calls regardless of particle count, instead of thousands of individual ones. There's deliberately no per-frame depth sort anymore either (there was one in the original ~260-point version): at particle-cloud density individual points barely occlude each other, so paying for an O(n log n) sort every frame bought little; depth still drives per-particle brightness/size, just not draw order. A standalone timing benchmark of the per-frame rotation+bucketing math (excluding actual Skia rendering) measured ~0.22ms for ~5000 particles — about 1% of the 16.7ms/frame budget at 60fps.

### Backend module layout (`backend/src/jarvis_backend/`)

`main.py` mounts `api/routes.py` (`/health`), `api/websocket.py` (`/ws/chat`), `api/memory.py` (`/memory/*`), `api/voice.py` (`/ws/voice`), and `api/tts.py` (`/ws/tts`) onto the FastAPI app. `config.py` uses `pydantic-settings` for `host`/`port`/`ollama_url`/`whitelisted_folders`/`memory_db_path`/`extraction_model`/`stt_*`/`tts_*` (env-prefixed `JARVIS_`, `.env`-loadable). `audio/` holds `stt.py` and `tts.py` (see above).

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
4. **Voice** (done, single-turn) — Whisper STT via `faster-whisper` (GPU, `/ws/voice`, `[VOICE]` dictation button) and XTTS-v2 TTS (GPU, `/ws/tts`) combined into a full spoken exchange via the `[PARLER]` button: record → transcribe → auto-send → hear the reply. Not a continuous listen-loop (would need echo cancellation + voice-activity endpointing).
5. **Extended actions** — file move/organize, launching programs, whitelisted internet access.
6. **Automation** — scheduled/event-triggered tasks.
