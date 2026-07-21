from fastapi import APIRouter, WebSocket, WebSocketDisconnect

from jarvis_backend.llm.ollama_client import stream_chat

router = APIRouter()


@router.websocket("/ws/chat")
async def chat_websocket(websocket: WebSocket) -> None:
    """Accept a connection, stream each reply back token by token as it's generated."""
    await websocket.accept()
    messages: list[dict] = []

    try:
        while True:
            user_text = await websocket.receive_text()
            messages.append({"role": "user", "content": user_text})

            assistant_reply = ""
            async for token in stream_chat(messages):
                assistant_reply += token
                await websocket.send_text(token)

            messages.append({"role": "assistant", "content": assistant_reply})
    except WebSocketDisconnect:
        pass
