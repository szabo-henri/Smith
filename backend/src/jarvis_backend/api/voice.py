import asyncio
import json
import logging

from fastapi import APIRouter, WebSocket, WebSocketDisconnect
from starlette.websockets import WebSocketState

from jarvis_backend.audio.stt import transcribe_pcm16

logger = logging.getLogger(__name__)

router = APIRouter()


@router.websocket("/ws/voice")
async def voice_websocket(websocket: WebSocket) -> None:
    """One connection transcribes exactly one spoken utterance.

    The client streams raw PCM16 mono 16kHz audio as binary frames while the
    mic is capturing (see audio/stt.py's SAMPLE_RATE), then sends
    {"type": "stop"} as a text frame once the user stops recording. There's
    no partial/incremental transcript: faster-whisper has no real streaming
    decode mode, so every binary frame is just buffered and the whole
    utterance is transcribed in one batch call after "stop" arrives. The
    server then replies with exactly one of {"type": "transcript", "text":
    str} or {"type": "error", "message": str}, and the client is expected to
    close (or reconnect for the next utterance) — this mirrors /ws/chat's
    "suggestion" pause in spirit (client-driven, one clear signal to resume)
    but is otherwise a separate protocol on a separate endpoint, since this
    one carries binary audio and /ws/chat is JSON-only.
    """
    await websocket.accept()
    audio_buffer = bytearray()

    try:
        while True:
            message = await websocket.receive()
            if message["type"] == "websocket.disconnect":
                return

            if (chunk := message.get("bytes")) is not None:
                audio_buffer.extend(chunk)
                continue

            if (text := message.get("text")) is not None:
                try:
                    payload = json.loads(text)
                except json.JSONDecodeError:
                    continue
                if payload.get("type") == "stop":
                    break

        transcript = await asyncio.to_thread(transcribe_pcm16, bytes(audio_buffer))
        await websocket.send_json({"type": "transcript", "text": transcript})
    except WebSocketDisconnect:
        pass
    except Exception:
        logger.exception("voice transcription failed")
        if websocket.client_state == WebSocketState.CONNECTED:
            await websocket.send_json(
                {"type": "error", "message": "La transcription a échoué."}
            )
