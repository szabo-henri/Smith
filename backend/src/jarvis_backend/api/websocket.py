from fastapi import APIRouter, WebSocket, WebSocketDisconnect

from jarvis_backend.llm.models_registry import AVAILABLE_MODELS, DEFAULT_MODEL, get_model_tag
from jarvis_backend.llm.ollama_client import stream_chat
from jarvis_backend.llm.suggestion import should_suggest_deep_model

router = APIRouter()


@router.websocket("/ws/chat")
async def chat_websocket(websocket: WebSocket) -> None:
    """Accept a connection, stream each reply back as JSON chunks.

    Each incoming message is {"message": str, "model": "fast" | "deep"}. The model
    choice is entirely client-driven: the backend only ever *suggests* switching to
    "deep" via a {"type": "suggestion", ...} chunk, it never changes the model itself.
    """
    await websocket.accept()
    messages: list[dict] = []

    try:
        while True:
            payload = await websocket.receive_json()
            user_text = payload["message"]
            model_key = payload.get("model")
            if model_key not in AVAILABLE_MODELS:
                model_key = DEFAULT_MODEL
            model_tag = get_model_tag(model_key)

            messages.append({"role": "user", "content": user_text})

            assistant_reply = ""
            async for token in stream_chat(messages, model_tag):
                assistant_reply += token
                await websocket.send_json({"type": "token", "content": token})

            messages.append({"role": "assistant", "content": assistant_reply})

            if model_key == "fast" and should_suggest_deep_model(user_text):
                await websocket.send_json(
                    {
                        "type": "suggestion",
                        "suggested_model": "deep",
                        "reason": "Cette demande semble nécessiter une analyse plus approfondie.",
                    }
                )

            await websocket.send_json({"type": "done"})
    except WebSocketDisconnect:
        pass
