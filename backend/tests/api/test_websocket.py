import json
import time
from pathlib import Path

from fastapi.testclient import TestClient

from jarvis_backend.actions import consent
from jarvis_backend.api import websocket as ws_mod
from jarvis_backend.config import settings
from jarvis_backend.llm.ollama_client import TextChunk, ToolCallsChunk
from jarvis_backend.main import app
from jarvis_backend.memory import models as memory_models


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


async def test_denial_only_scopes_this_turn_not_future_identical_requests(monkeypatch, tmp_path):
    """Regression test for the "stuck after one denial" bug: consent.py never
    stores a negative/denied state (only grants, in `_authorized_projects`),
    so on paper a later identical request should always reach a fresh
    consent_request. In practice it didn't reliably: the denied round-trip
    (assistant tool_calls + the "refused by user" tool error) stayed in the
    persisted `messages` history, and on a plain repeat the model could see
    its own prior refusal there and echo it instead of attempting the tool
    call again — confirmed against the real model (~1/4 retries). The fix
    scrubs that denied round from history once its turn ends, so a later,
    distinct user message always starts clean.

    Simulates: request -> denied -> identical request again -> must produce
    a *second* consent_request (not a silent, tool-less refusal), and the
    denied round must no longer be present in `messages` afterwards.
    """
    project_dir = tmp_path / "frontend"
    project_dir.mkdir()
    monkeypatch.setattr(settings, "whitelisted_folders", [str(tmp_path)])

    def make_fake_stream_chat(final_text: str):
        calls: list[dict | None] = []

        async def fake_stream_chat(messages, model_tag, tools=None):
            calls.append(tools)
            if len(calls) == 1:
                yield ToolCallsChunk(
                    [{"function": {"name": "list_directory", "arguments": {"path": "frontend"}}}]
                )
            else:
                yield TextChunk(final_text)

        return fake_stream_chat

    session_id = "test-session-denial"
    messages: list[dict] = []

    try:
        # Turn 1: request denied.
        fake_ws1 = _FakeWebSocket(incoming=[{"granted": False}])
        messages.append({"role": "user", "content": "Liste les fichiers du dossier frontend"})
        monkeypatch.setattr(
            ws_mod, "stream_chat", make_fake_stream_chat("Désolé, l'accès a été refusé.")
        )
        await ws_mod._run_turn(fake_ws1, messages, "qwen2.5-coder:14b", session_id)

        assert len(fake_ws1.sent) and fake_ws1.sent[0]["type"] == "consent_request"
        # The denied round-trip must not linger in the persisted history:
        # only the user message and the final apology text should remain.
        assert messages == [
            {"role": "user", "content": "Liste les fichiers du dossier frontend"},
            {"role": "assistant", "content": "Désolé, l'accès a été refusé."},
        ]

        # Turn 2: the exact same request again.
        fake_ws2 = _FakeWebSocket(incoming=[{"granted": True}])
        messages.append({"role": "user", "content": "Liste les fichiers du dossier frontend"})
        monkeypatch.setattr(
            ws_mod, "stream_chat", make_fake_stream_chat("Voici le contenu du dossier frontend.")
        )
        await ws_mod._run_turn(fake_ws2, messages, "qwen2.5-coder:14b", session_id)
    finally:
        consent.clear_session(session_id)

    # A brand new consent_request must fire — not a silent reuse of the
    # earlier denial and not a tool-less refusal.
    consent_requests = [f for f in fake_ws2.sent if f.get("type") == "consent_request"]
    assert len(consent_requests) == 1
    assert consent_requests[0]["project_path"] == "frontend"

    action_events = [f for f in fake_ws2.sent if f.get("type") == "action"]
    assert len(action_events) == 1
    assert action_events[0]["status"] == "success"

    tokens2 = "".join(f["content"] for f in fake_ws2.sent if f.get("type") == "token")
    assert tokens2 == "Voici le contenu du dossier frontend."


async def test_tools_schema_is_offered_again_on_each_new_conversation_turn(monkeypatch, tmp_path):
    """Regression test for a hypothesized (but disproven — see below) second
    bug: that dropping `tools` after a turn's first round might have been
    scoped to the whole conversation instead of to that one turn, so a later,
    unrelated user message needing its own tool call would never get one
    offered again. `_run_turn` is called fresh per user message with its own
    round counter, so this already doesn't happen — this test pins that down.

    Two distinct requests in the same conversation (`messages` accumulates
    across both `_run_turn` calls, same session), each needing a tool call in
    a *different* project, so each must independently trigger its own
    consent_request and both must reach real execution.
    """
    backend_dir = tmp_path / "backend"
    backend_dir.mkdir()
    frontend_dir = tmp_path / "frontend"
    frontend_dir.mkdir()
    (frontend_dir / "pubspec.yaml").write_text("name: jarvis\n")
    monkeypatch.setattr(settings, "whitelisted_folders", [str(tmp_path)])

    tools_seen_per_turn: list[list[dict | None]] = []

    def make_fake_stream_chat(tool_call: dict, final_text: str):
        calls: list[dict | None] = []
        tools_seen_per_turn.append(calls)

        async def fake_stream_chat(messages, model_tag, tools=None):
            calls.append(tools)
            if len(calls) == 1:
                yield ToolCallsChunk([tool_call])
            else:
                yield TextChunk(final_text)

        return fake_stream_chat

    session_id = "test-session-multiturn"
    messages: list[dict] = []
    fake_ws = _FakeWebSocket(incoming=[{"granted": True}])

    try:
        messages.append({"role": "user", "content": "Liste les fichiers du dossier backend"})
        monkeypatch.setattr(
            ws_mod,
            "stream_chat",
            make_fake_stream_chat(
                {"function": {"name": "list_directory", "arguments": {"path": "backend"}}},
                "Voici le contenu du dossier backend.",
            ),
        )
        await ws_mod._run_turn(fake_ws, messages, "qwen2.5-coder:14b", session_id)

        fake_ws._incoming.append({"granted": True})
        messages.append({"role": "user", "content": "Lis le fichier pubspec.yaml du frontend"})
        monkeypatch.setattr(
            ws_mod,
            "stream_chat",
            make_fake_stream_chat(
                {"function": {"name": "read_file", "arguments": {"path": "frontend/pubspec.yaml"}}},
                "Voici le contenu de pubspec.yaml.",
            ),
        )
        await ws_mod._run_turn(fake_ws, messages, "qwen2.5-coder:14b", session_id)
    finally:
        consent.clear_session(session_id)

    assert len(tools_seen_per_turn) == 2
    for calls in tools_seen_per_turn:
        # Each turn independently offers `tools` on its own first round —
        # proves the scoping is per-turn, not "once per conversation".
        assert calls[0] == ws_mod.TOOLS
        assert calls[1] is None

    consent_requests = [f for f in fake_ws.sent if f.get("type") == "consent_request"]
    assert len(consent_requests) == 2
    assert {r["project_path"] for r in consent_requests} == {"backend", "frontend"}

    action_events = [f for f in fake_ws.sent if f.get("type") == "action"]
    assert [a["action_name"] for a in action_events] == ["list_directory", "read_file"]
    assert all(a["status"] == "success" for a in action_events)


def _wait_for_conversations(db_path: Path, timeout: float = 2.0) -> list[memory_models.Conversation]:
    """Polls for the fire-and-forget recording task to land — it runs on a
    background thread scheduled via asyncio.create_task, so there's no
    synchronous point in the test to await it directly.
    """
    deadline = time.monotonic() + timeout
    conversations: list[memory_models.Conversation] = []
    while time.monotonic() < deadline:
        conversations = memory_models.get_conversations_since(db_path, None)
        if conversations:
            return conversations
        time.sleep(0.02)
    return conversations


def test_full_websocket_exchange_records_a_conversation_row(monkeypatch, tmp_path):
    """End-to-end through the real /ws/chat handler (not _run_turn called
    directly, like the tests above) — proves the recording added in
    chat_websocket/_schedule_conversation_recording is actually wired into
    the live connection, not just exercised in isolation. Only the final
    user-visible exchange should be recorded, plain text, no tool-calling
    noise, since this turn never calls a tool.
    """
    db_path = tmp_path / "memory.db"
    monkeypatch.setattr(memory_models, "DEFAULT_DB_PATH", db_path)

    async def fake_stream_chat(messages, model_tag, tools=None):
        yield TextChunk("Bonjour Henri, comment puis-je t'aider ?")

    monkeypatch.setattr(ws_mod, "stream_chat", fake_stream_chat)

    with TestClient(app).websocket_connect("/ws/chat") as websocket:
        websocket.send_json({"message": "Salut JARVIS", "model": "fast"})
        events = []
        while True:
            event = websocket.receive_json()
            events.append(event)
            if event.get("type") == "done":
                break

    assert any(e.get("type") == "token" for e in events)

    conversations = _wait_for_conversations(db_path)
    assert len(conversations) == 1
    conversation = conversations[0]
    assert conversation.model == "qwen2.5-coder:14b"
    assert "Salut JARVIS" in conversation.transcript
    assert "Bonjour Henri, comment puis-je t'aider ?" in conversation.transcript
