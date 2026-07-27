import json
from pathlib import Path

from jarvis_backend.actions import consent
from jarvis_backend.api import websocket as ws_mod
from jarvis_backend.config import settings
from jarvis_backend.llm.ollama_client import TextChunk, ToolCallsChunk


class _FakeWebSocket:
    """Records outgoing frames and replays a scripted list of incoming ones."""

    def __init__(self, incoming: list[dict]) -> None:
        self._incoming = list(incoming)
        self.sent: list[dict] = []

    async def send_json(self, data: dict) -> None:
        self.sent.append(data)

    async def receive_json(self) -> dict:
        return self._incoming.pop(0)


async def test_tool_result_round_trip_drops_tools_schema_after_first_round(
    monkeypatch, tmp_path
):
    """Regression test: once a tool has actually run, the follow-up call to
    Ollama must not offer the `tools` schema again. Confirmed against the
    real qwen2.5-coder:14b model that, if `tools` is kept in the payload
    after a tool result comes back, the model just re-emits the same call
    instead of answering — eventually as a fenced-code echo that streams as
    plain text and reaches the user in place of a real answer. This is what
    the "degraded / content-based tool call" consent flow must not do: the
    turn must still resolve to a genuine natural-language reply once the
    action has been granted and executed.
    """
    project_dir = tmp_path / "backend"
    project_dir.mkdir()
    (project_dir / "pyproject.toml").write_text("[project]\n")
    monkeypatch.setattr(settings, "whitelisted_folders", [str(tmp_path)])

    calls: list[dict | None] = []

    async def fake_stream_chat(messages, model_tag, tools=None):
        calls.append(tools)
        if len(calls) == 1:
            yield ToolCallsChunk(
                [{"function": {"name": "list_directory", "arguments": {"path": "backend"}}}]
            )
        else:
            yield TextChunk("Voici le contenu du dossier.")

    monkeypatch.setattr(ws_mod, "stream_chat", fake_stream_chat)

    session_id = "test-session"
    fake_ws = _FakeWebSocket(incoming=[{"granted": True}])
    messages = [{"role": "user", "content": "Liste les fichiers du dossier backend"}]

    try:
        await ws_mod._run_turn(fake_ws, messages, "qwen2.5-coder:14b", session_id)
    finally:
        consent.clear_session(session_id)

    assert len(calls) == 2
    assert calls[0] == ws_mod.TOOLS  # first round offers the tool schema
    assert calls[1] is None  # follow-up round must not, once a tool has run

    tokens = "".join(f["content"] for f in fake_ws.sent if f.get("type") == "token")
    assert tokens == "Voici le contenu du dossier."
    assert json.loads(json.dumps(tokens))  # sanity: plain string, not leaked JSON tool-call shape

    action_events = [f for f in fake_ws.sent if f.get("type") == "action"]
    assert len(action_events) == 1
    assert action_events[0]["action_name"] == "list_directory"
    assert action_events[0]["status"] == "success"

    assert messages[-1] == {"role": "assistant", "content": "Voici le contenu du dossier."}
