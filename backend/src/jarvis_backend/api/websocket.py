from fastapi import APIRouter, WebSocket, WebSocketDisconnect

from jarvis_backend.llm.models_registry import AVAILABLE_MODELS, DEFAULT_MODEL, get_model_tag
from jarvis_backend.llm.ollama_client import stream_chat
from jarvis_backend.llm.suggestion import should_suggest_deep_model

router = APIRouter()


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
    """
    await websocket.accept()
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

            assistant_reply = ""
            async for token in stream_chat(messages, model_tag):
                assistant_reply += token
                await websocket.send_json({"type": "token", "content": token})

            messages.append({"role": "assistant", "content": assistant_reply})
            await websocket.send_json({"type": "done"})
    except WebSocketDisconnect:
        pass
