import asyncio
import json
import logging
import uuid
from datetime import datetime, timezone

from fastapi import APIRouter, WebSocket, WebSocketDisconnect

from jarvis_backend.actions import audit, consent
from jarvis_backend.actions.registry import ACTIONS, TOOLS
from jarvis_backend.actions.sandbox import SandboxViolationError, resolve_and_validate
from jarvis_backend.config import settings
from jarvis_backend.llm.models_registry import AVAILABLE_MODELS, DEFAULT_MODEL, get_model_tag
from jarvis_backend.llm.ollama_client import TextChunk, ToolCallsChunk, stream_chat
from jarvis_backend.llm.suggestion import should_suggest_deep_model
from jarvis_backend.memory import models as memory_models

logger = logging.getLogger(__name__)

router = APIRouter()

# Bounds how many tool-call round-trips a single turn can chain, so a model
# that never settles on a plain-text answer can't hang the connection forever.
MAX_TOOL_ROUNDS = 8

_ACTION_REASONS = {
    "list_directory": "lister le contenu de ce dossier",
    "read_file": "lire des fichiers dans ce dossier",
    "search_files": "rechercher dans ce dossier",
}

# Seeded as the first message of every connection's history — without this,
# qwen2.5-coder:14b occasionally answers in character as "Claude, made by
# Anthropic" instead of its actual identity, since nothing in the request
# otherwise tells it who it's supposed to be. Deliberately minimal: just
# enough to stabilize identity, not a personality/behavior spec.
_IDENTITY_SYSTEM_PROMPT = (
    "Tu es Nemo, l'assistant personnel local de Henri. Réponds en français, "
    "de manière directe et utile."
)


def _resolve_model_key(raw: str | None) -> str:
    return raw if raw in AVAILABLE_MODELS else DEFAULT_MODEL


@router.websocket("/ws/chat")
async def chat_websocket(websocket: WebSocket) -> None:
    """Accept a connection, stream each reply back as JSON chunks.

    Each incoming user message is {"message": str, "model": "fast" | "deep"}. If the
    message looks like it warrants the "deep" model and the user is on "fast", a
    {"type": "suggestion", ...} chunk is sent and generation *waits* for the client
    to reply with {"type": "confirm", "model": ...} before calling Ollama at all —
    that avoids burning time and tokens on the small model for a reply the user is
    about to discard. The model choice is always the client's: the server suggests,
    it never switches anything on its own.

    Once generation starts, the model may call filesystem tools (see actions/). The
    first time a turn touches a given "project" (see actions/consent.py) in this
    session, the server pauses mid-turn and sends {"type": "consent_request", ...},
    waiting for {"type": "consent_response", "granted": bool} before running the
    action — read-only actions are otherwise auto-approved once a project's been
    granted, but access to a *new* project is never assumed, and a denial is never
    retried within the same exchange.
    """
    await websocket.accept()
    session_id = str(uuid.uuid4())
    messages: list[dict] = [{"role": "system", "content": _IDENTITY_SYSTEM_PROMPT}]
    # Fire-and-forget conversation-recording tasks (see
    # _schedule_conversation_recording) — kept referenced so asyncio doesn't
    # garbage-collect them mid-write; discarded as each finishes.
    pending_recordings: set[asyncio.Task] = set()

    try:
        while True:
            payload = await websocket.receive_json()
            user_text = payload["message"]
            model_key = _resolve_model_key(payload.get("model"))
            turn_started_at = datetime.now(tz=timezone.utc)

            if model_key == "fast" and should_suggest_deep_model(user_text):
                await websocket.send_json(
                    {
                        "type": "suggestion",
                        "suggested_model": "deep",
                        "reason": "Cette demande semble nécessiter une analyse plus approfondie.",
                    }
                )
                confirmation = await websocket.receive_json()
                model_key = _resolve_model_key(confirmation.get("model"))

            model_tag = get_model_tag(model_key)
            messages.append({"role": "user", "content": user_text})

            final_text = await _run_turn(websocket, messages, model_tag, session_id)
            await websocket.send_json({"type": "done"})

            _schedule_conversation_recording(
                pending_recordings, session_id, user_text, final_text, model_tag, turn_started_at
            )
    except WebSocketDisconnect:
        pass
    finally:
        consent.clear_session(session_id)


async def _run_turn(websocket: WebSocket, messages: list[dict], model_tag: str, session_id: str) -> str:
    """Runs one assistant turn to completion: streams text tokens to the
    client, and along the way executes any tool calls the model makes (gated
    by per-project consent), looping back to Ollama with the tool results
    until it produces a plain-text answer.

    Returns that final, user-visible text — either the model's own answer,
    or (rare) the tool-round-limit notice — so the caller can record the
    completed exchange for later memory extraction (see
    _schedule_conversation_recording) without re-deriving it from `messages`,
    which by then may have had a denied tool round scrubbed out of it (see
    _scrub_denied_rounds) and doesn't cleanly separate "this turn's answer"
    from everything before it anyway.
    """
    # (assistant_index, tool_index) pairs for rounds where the user denied
    # consent — scrubbed from `messages` once the turn ends (see below).
    denied_rounds: list[tuple[int, int]] = []

    for round_index in range(MAX_TOOL_ROUNDS):
        tool_calls: list[dict] | None = None
        assistant_text = ""

        # Only offer the tool schema on a turn's first round. Confirmed
        # against the local model: once a tool has actually run,
        # qwen2.5-coder:14b keeps re-emitting the same call verbatim instead
        # of using the tool result if `tools` stays in the payload — it
        # eventually echoes it inside a fenced code block, which streams as
        # ordinary text (see stream_chat) and would otherwise reach the user
        # as if it were the real answer. Dropping `tools` after round one
        # makes it synthesize an actual answer instead. The disguised-call
        # fallback in stream_chat is shape-based, not `tools`-gated, so a
        # genuine follow-up call the model still emits is still caught.
        round_tools = TOOLS if round_index == 0 else None

        async for chunk in stream_chat(messages, model_tag, tools=round_tools):
            if isinstance(chunk, ToolCallsChunk):
                tool_calls = chunk.tool_calls
                break
            assistant_text += chunk.content
            await websocket.send_json({"type": "token", "content": chunk.content})

        if not tool_calls:
            messages.append({"role": "assistant", "content": assistant_text})
            _scrub_denied_rounds(messages, denied_rounds)
            return assistant_text

        assistant_index = len(messages)
        messages.append({"role": "assistant", "content": assistant_text, "tool_calls": tool_calls})

        for call in tool_calls:
            tool_index = len(messages)
            result, denied = await _execute_tool_call(websocket, call, session_id)
            messages.append({"role": "tool", "content": json.dumps(result)})
            if denied:
                denied_rounds.append((assistant_index, tool_index))

    _scrub_denied_rounds(messages, denied_rounds)
    limit_notice = "\n\n[Nemo a atteint la limite d'appels d'outils pour cette réponse.]"
    await websocket.send_json({"type": "token", "content": limit_notice})
    return limit_notice


def _schedule_conversation_recording(
    pending: set[asyncio.Task],
    session_id: str,
    user_text: str,
    assistant_text: str,
    model_tag: str,
    started_at: datetime,
) -> None:
    """Persists this turn's final user/assistant exchange for later batch
    extraction (see memory/extraction.py) — never the intermediate
    tool-calling rounds (the raw function-call, the `role: tool` results),
    which never reached the user as visible chat content and would just be
    noise for the extraction model.

    Fire-and-forget: `record_conversation` is blocking sqlite3 I/O, so it
    runs in a thread via `asyncio.to_thread`, and that's wrapped in a task
    rather than awaited — scheduling it must never delay the "done" frame
    already sent, or the next `receive_json()` in the main loop. The task is
    kept in `pending` (and untracked via the done callback) purely so
    asyncio doesn't garbage-collect it mid-write; nothing here needs its
    result. A failure to record is logged, not surfaced to the client —
    losing a memory-extraction input is not a chat-breaking problem.
    """
    transcript = f"Henri : {user_text}\nNemo : {assistant_text}"

    task = asyncio.create_task(
        asyncio.to_thread(
            memory_models.record_conversation,
            memory_models.DEFAULT_DB_PATH,
            session_id,
            transcript,
            model_tag,
            started_at,
            datetime.now(tz=timezone.utc),
        )
    )
    pending.add(task)
    task.add_done_callback(pending.discard)
    task.add_done_callback(_log_recording_failure)


def _log_recording_failure(task: asyncio.Task) -> None:
    if task.cancelled():
        return
    exc = task.exception()
    if exc is not None:
        logger.warning("failed to record conversation for memory extraction", exc_info=exc)


def _scrub_denied_rounds(messages: list[dict], denied_rounds: list[tuple[int, int]]) -> None:
    """Drops the assistant tool-call + tool-result message pairs produced by
    a user-denied consent request from the *persisted* conversation history.

    A denial is scoped to the attempt it answered, not to the project for
    the rest of the session (see actions/consent.py — there's no "denied"
    state stored anywhere, only granted projects). But leaving the denied
    round in `messages` still biases later turns in practice: the model can
    see its own prior tool_calls/tool/apology exchange and, on a plain
    repeat of the same request, sometimes echoes that old refusal instead of
    attempting the call again — confirmed against the local model, roughly
    1 in 4 retries. Removing the pair once this turn is done (the model has
    already used it to answer *this* message) means a later, distinct user
    message always reaches _execute_tool_call with a clean slate and a real
    consent_request.
    """
    for index in sorted({i for pair in denied_rounds for i in pair}, reverse=True):
        del messages[index]


async def _execute_tool_call(websocket: WebSocket, call: dict, session_id: str) -> tuple[dict, bool]:
    """Validates, consent-gates, runs, and audit-logs a single tool call.

    Never lets the LLM run anything but one of the whitelisted ACTIONS below —
    there is no code path here that shells out or evals model-controlled input.

    Returns `(result, denied)`: `denied` is True only for a user-denied
    consent request, so the caller can scrub that round from the persisted
    history afterwards (see `_scrub_denied_rounds`) — a sandbox violation or
    an action-level error isn't scrubbed, only an explicit user "no".
    """
    function = call.get("function", {})
    name = function.get("name")

    raw_arguments = function.get("arguments") or {}
    if isinstance(raw_arguments, str):
        try:
            raw_arguments = json.loads(raw_arguments)
        except json.JSONDecodeError:
            raw_arguments = {}
    arguments = dict(raw_arguments)

    action = ACTIONS.get(name)
    if action is None:
        audit.log_action(name or "unknown", arguments, "error", reason="unknown action requested")
        return {"error": f"Unknown action '{name}'"}, False

    allowed_roots = settings.whitelisted_folders
    path_arg = arguments.get("path", ".")

    try:
        resolved = resolve_and_validate(path_arg, allowed_roots)
    except SandboxViolationError as exc:
        audit.log_action(name, arguments, "denied", reason=str(exc))
        return {"error": str(exc)}, False

    project = consent.project_for_path(resolved, allowed_roots)

    if not consent.is_project_authorized(session_id, project):
        audit.log_action(name, arguments, "awaiting_consent", reason=f"project not yet authorized: {project}")
        await websocket.send_json(
            {
                "type": "consent_request",
                "project_path": consent.display_path(project, allowed_roots),
                "action_name": name,
                "reason": (
                    f"Nemo souhaite {_ACTION_REASONS.get(name, 'accéder à ce dossier')} "
                    "pour répondre à votre question."
                ),
            }
        )
        decision = await websocket.receive_json()
        granted = bool(decision.get("granted"))

        if not granted:
            audit.log_action(name, arguments, "denied", reason="user denied consent")
            return {"error": f"L'accès à '{project.name}' a été refusé par l'utilisateur."}, True

        consent.authorize_project(session_id, project)

    try:
        # Filesystem I/O is sync; run off the event loop so a big directory
        # search doesn't stall every other connection this server is handling.
        result = await asyncio.to_thread(action, **arguments)
    except Exception as exc:  # action implementations already trap their own errors; last resort
        audit.log_action(name, arguments, "error", reason=str(exc))
        return {"error": "internal error running the action"}, False

    status = "error" if isinstance(result, dict) and "error" in result else "success"
    audit.log_action(name, arguments, status)
    await websocket.send_json(
        {"type": "action", "action_name": name, "parameters": arguments, "status": status}
    )
    return result, False
