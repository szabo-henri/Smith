import asyncio
import json
import uuid

from fastapi import APIRouter, WebSocket, WebSocketDisconnect

from jarvis_backend.actions import audit, consent
from jarvis_backend.actions.registry import ACTIONS, TOOLS
from jarvis_backend.actions.sandbox import SandboxViolationError, resolve_and_validate
from jarvis_backend.config import settings
from jarvis_backend.llm.models_registry import AVAILABLE_MODELS, DEFAULT_MODEL, get_model_tag
from jarvis_backend.llm.ollama_client import TextChunk, ToolCallsChunk, stream_chat
from jarvis_backend.llm.suggestion import should_suggest_deep_model

router = APIRouter()

# Bounds how many tool-call round-trips a single turn can chain, so a model
# that never settles on a plain-text answer can't hang the connection forever.
MAX_TOOL_ROUNDS = 8

_ACTION_REASONS = {
    "list_directory": "lister le contenu de ce dossier",
    "read_file": "lire des fichiers dans ce dossier",
    "search_files": "rechercher dans ce dossier",
}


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
    messages: list[dict] = []

    try:
        while True:
            payload = await websocket.receive_json()
            user_text = payload["message"]
            model_key = _resolve_model_key(payload.get("model"))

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

            await _run_turn(websocket, messages, model_tag, session_id)
            await websocket.send_json({"type": "done"})
    except WebSocketDisconnect:
        pass
    finally:
        consent.clear_session(session_id)


async def _run_turn(websocket: WebSocket, messages: list[dict], model_tag: str, session_id: str) -> None:
    """Runs one assistant turn to completion: streams text tokens to the
    client, and along the way executes any tool calls the model makes (gated
    by per-project consent), looping back to Ollama with the tool results
    until it produces a plain-text answer.
    """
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
            return

        messages.append({"role": "assistant", "content": assistant_text, "tool_calls": tool_calls})

        for call in tool_calls:
            result = await _execute_tool_call(websocket, call, session_id)
            messages.append({"role": "tool", "content": json.dumps(result)})

    await websocket.send_json(
        {
            "type": "token",
            "content": "\n\n[JARVIS a atteint la limite d'appels d'outils pour cette réponse.]",
        }
    )


async def _execute_tool_call(websocket: WebSocket, call: dict, session_id: str) -> dict:
    """Validates, consent-gates, runs, and audit-logs a single tool call.

    Never lets the LLM run anything but one of the whitelisted ACTIONS below —
    there is no code path here that shells out or evals model-controlled input.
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
        return {"error": f"Unknown action '{name}'"}

    allowed_roots = settings.whitelisted_folders
    path_arg = arguments.get("path", ".")

    try:
        resolved = resolve_and_validate(path_arg, allowed_roots)
    except SandboxViolationError as exc:
        audit.log_action(name, arguments, "denied", reason=str(exc))
        return {"error": str(exc)}

    project = consent.project_for_path(resolved, allowed_roots)

    if not consent.is_project_authorized(session_id, project):
        audit.log_action(name, arguments, "awaiting_consent", reason=f"project not yet authorized: {project}")
        await websocket.send_json(
            {
                "type": "consent_request",
                "project_path": consent.display_path(project, allowed_roots),
                "action_name": name,
                "reason": (
                    f"JARVIS souhaite {_ACTION_REASONS.get(name, 'accéder à ce dossier')} "
                    "pour répondre à votre question."
                ),
            }
        )
        decision = await websocket.receive_json()
        granted = bool(decision.get("granted"))

        if not granted:
            audit.log_action(name, arguments, "denied", reason="user denied consent")
            return {"error": f"L'accès à '{project.name}' a été refusé par l'utilisateur."}

        consent.authorize_project(session_id, project)

    try:
        # Filesystem I/O is sync; run off the event loop so a big directory
        # search doesn't stall every other connection this server is handling.
        result = await asyncio.to_thread(action, **arguments)
    except Exception as exc:  # action implementations already trap their own errors; last resort
        audit.log_action(name, arguments, "error", reason=str(exc))
        return {"error": "internal error running the action"}

    status = "error" if isinstance(result, dict) and "error" in result else "success"
    audit.log_action(name, arguments, status)
    await websocket.send_json(
        {"type": "action", "action_name": name, "parameters": arguments, "status": status}
    )
    return result
