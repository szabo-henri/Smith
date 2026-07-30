import asyncio
import logging

from fastapi import APIRouter, WebSocket, WebSocketDisconnect
from starlette.websockets import WebSocketState

from jarvis_backend.audio.tts import synthesize

logger = logging.getLogger(__name__)

router = APIRouter()

# Wire-transport chunk size for streaming synthesized audio back to the
# client — unrelated to generation-time chunking (synthesis is one batch
# call, see audio/tts.py); this just avoids handing the client one
# multi-hundred-KB frame in a single shot.
_CHUNK_BYTES = 32 * 1024


@router.websocket("/ws/tts")
async def tts_websocket(websocket: WebSocket) -> None:
    """One connection synthesizes exactly one piece of text.

    The client sends a single JSON text frame {"text": str}; the server
    synthesizes it (audio/tts.py — one batch call, not incremental) and
    streams the resulting PCM16 mono 24kHz audio (SAMPLE_RATE) back as
    binary frames of _CHUNK_BYTES each, then a final {"type": "done"} frame.
    On failure, sends {"type": "error", "message": str} instead of "done".
    Mirrors /ws/voice's one-shot-per-connection shape (see api/voice.py) but
    for the opposite direction of the pipeline.
    """
    await websocket.accept()

    try:
        payload = await websocket.receive_json()
        text = payload.get("text", "")

        audio_bytes = await asyncio.to_thread(synthesize, text)

        for offset in range(0, len(audio_bytes), _CHUNK_BYTES):
            await websocket.send_bytes(audio_bytes[offset : offset + _CHUNK_BYTES])

        await websocket.send_json({"type": "done"})
    except WebSocketDisconnect:
        pass
    except Exception:
        logger.exception("speech synthesis failed")
        if websocket.client_state == WebSocketState.CONNECTED:
            await websocket.send_json(
                {"type": "error", "message": "La synthèse vocale a échoué."}
            )
