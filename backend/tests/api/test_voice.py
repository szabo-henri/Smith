from fastapi.testclient import TestClient

from jarvis_backend.api import voice as voice_mod
from jarvis_backend.main import app


def test_voice_websocket_buffers_audio_until_stop_then_replies_with_transcript(monkeypatch):
    received_audio: list[bytes] = []

    def fake_transcribe(audio_bytes: bytes) -> str:
        received_audio.append(audio_bytes)
        return "Bonjour Nemo"

    monkeypatch.setattr(voice_mod, "transcribe_pcm16", fake_transcribe)

    with TestClient(app).websocket_connect("/ws/voice") as websocket:
        websocket.send_bytes(b"\x01\x02")
        websocket.send_bytes(b"\x03\x04")
        websocket.send_json({"type": "stop"})
        event = websocket.receive_json()

    assert event == {"type": "transcript", "text": "Bonjour Nemo"}
    assert received_audio == [b"\x01\x02\x03\x04"]


def test_voice_websocket_reports_transcription_failure_as_error_frame(monkeypatch):
    def fake_transcribe(audio_bytes: bytes) -> str:
        raise RuntimeError("model exploded")

    monkeypatch.setattr(voice_mod, "transcribe_pcm16", fake_transcribe)

    with TestClient(app).websocket_connect("/ws/voice") as websocket:
        websocket.send_bytes(b"\x01\x02")
        websocket.send_json({"type": "stop"})
        event = websocket.receive_json()

    assert event == {"type": "error", "message": "La transcription a échoué."}


def test_voice_websocket_ignores_non_stop_text_frames(monkeypatch):
    def fake_transcribe(audio_bytes: bytes) -> str:
        return "ok" if audio_bytes == b"\x09" else "wrong"

    monkeypatch.setattr(voice_mod, "transcribe_pcm16", fake_transcribe)

    with TestClient(app).websocket_connect("/ws/voice") as websocket:
        websocket.send_bytes(b"\x09")
        websocket.send_json({"type": "not_a_stop_signal"})
        websocket.send_json({"type": "stop"})
        event = websocket.receive_json()

    assert event == {"type": "transcript", "text": "ok"}
