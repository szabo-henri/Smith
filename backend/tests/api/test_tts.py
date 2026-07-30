from fastapi.testclient import TestClient

from jarvis_backend.api import tts as tts_mod
from jarvis_backend.main import app


def test_tts_websocket_streams_synthesized_audio_then_done(monkeypatch):
    monkeypatch.setattr(tts_mod, "_CHUNK_BYTES", 4)
    received_text: list[str] = []

    def fake_synthesize(text: str) -> bytes:
        received_text.append(text)
        return b"\x01\x02\x03\x04\x05\x06"

    monkeypatch.setattr(tts_mod, "synthesize", fake_synthesize)

    with TestClient(app).websocket_connect("/ws/tts") as websocket:
        websocket.send_json({"text": "Bonjour Henri"})
        chunk1 = websocket.receive_bytes()
        chunk2 = websocket.receive_bytes()
        done_event = websocket.receive_json()

    assert received_text == ["Bonjour Henri"]
    # Chunked at _CHUNK_BYTES (4), not sent as one giant frame.
    assert chunk1 == b"\x01\x02\x03\x04"
    assert chunk2 == b"\x05\x06"
    assert done_event == {"type": "done"}


def test_tts_websocket_sends_no_audio_frames_for_empty_synthesis(monkeypatch):
    monkeypatch.setattr(tts_mod, "synthesize", lambda text: b"")

    with TestClient(app).websocket_connect("/ws/tts") as websocket:
        websocket.send_json({"text": ""})
        event = websocket.receive_json()

    assert event == {"type": "done"}


def test_tts_websocket_reports_synthesis_failure_as_error_frame(monkeypatch):
    def fake_synthesize(text: str) -> bytes:
        raise RuntimeError("GPU exploded")

    monkeypatch.setattr(tts_mod, "synthesize", fake_synthesize)

    with TestClient(app).websocket_connect("/ws/tts") as websocket:
        websocket.send_json({"text": "Bonjour"})
        event = websocket.receive_json()

    assert event == {"type": "error", "message": "La synthèse vocale a échoué."}
