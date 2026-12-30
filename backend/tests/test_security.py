import pytest
from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

from jarvis_backend.main import app

LOCAL = {"host": "127.0.0.1:8000"}


@pytest.mark.parametrize("path", ["/ws/chat", "/ws/voice", "/ws/tts"])
def test_websocket_from_a_web_page_is_refused(path: str) -> None:
    headers = {**LOCAL, "origin": "https://evil.example"}
    with pytest.raises(WebSocketDisconnect):
        with TestClient(app).websocket_connect(path, headers=headers):
            pass


def test_websocket_from_the_desktop_app_is_accepted() -> None:
    with TestClient(app).websocket_connect("/ws/chat", headers=LOCAL):
        pass


@pytest.mark.parametrize(
    "headers",
    [{**LOCAL, "origin": "https://evil.example"}, {"host": "rebound.evil.example:8000"}],
)
def test_http_from_a_web_page_is_refused(headers: dict) -> None:
    assert TestClient(app).get("/health", headers=headers).status_code == 403


@pytest.mark.parametrize("host", ["127.0.0.1:8000", "localhost:8000", "[::1]:8000"])
def test_local_http_is_accepted(host: str) -> None:
    assert TestClient(app).get("/health", headers={"host": host}).status_code == 200
