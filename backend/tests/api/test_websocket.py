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


async def test_move_file_prompts_fresh_on_every_call_unlike_reads(monkeypatch, tmp_path):
    """Simple-confirmation tier (docs/ARCHITECTURE.md §4): unlike read
    actions, which only prompt the first time a turn touches a given project
    (see actions/consent.py's per-session cache), a filesystem-mutating
    action must prompt every single time — proven here by moving two
    different files out of the same already-authorized folder in a row and
    requiring two separate consent_request frames, not one.
    """
    root = tmp_path / "sandbox_test"
    root.mkdir()
    (root / "a.txt").write_text("a")
    (root / "b.txt").write_text("b")
    monkeypatch.setattr(settings, "whitelisted_folders", [str(tmp_path)])

    session_id = "test-write-session"
    consent.authorize_project(session_id, root.resolve())  # read access already granted

    try:
        call_a = {
            "function": {
                "name": "move_file",
                "arguments": {"source": "sandbox_test/a.txt", "destination": "sandbox_test/moved_a.txt"},
            }
        }
        call_b = {
            "function": {
                "name": "move_file",
                "arguments": {"source": "sandbox_test/b.txt", "destination": "sandbox_test/moved_b.txt"},
            }
        }
        fake_ws = _FakeWebSocket(incoming=[{"granted": True}, {"granted": True}])

        result_a, denied_a = await ws_mod._execute_tool_call(fake_ws, call_a, session_id)
        result_b, denied_b = await ws_mod._execute_tool_call(fake_ws, call_b, session_id)
    finally:
        consent.clear_session(session_id)

    assert denied_a is False and denied_b is False
    assert "error" not in result_a and "error" not in result_b
    assert (root / "moved_a.txt").exists()
    assert (root / "moved_b.txt").exists()

    consent_requests = [f for f in fake_ws.sent if f.get("type") == "consent_request"]
    assert len(consent_requests) == 2
    assert consent_requests[0]["project_path"] == "sandbox_test/a.txt → sandbox_test/moved_a.txt"
    assert consent_requests[1]["project_path"] == "sandbox_test/b.txt → sandbox_test/moved_b.txt"


async def test_move_file_outside_sandbox_blocked_before_confirmation(monkeypatch, tmp_path):
    """The non-negotiable constraint: an out-of-sandbox destination must be
    refused before any confirmation card is shown. `incoming=[]` proves this
    — if the code path ever called `receive_json()`, popping from the empty
    list would raise instead of the test passing.
    """
    root = tmp_path / "sandbox_test"
    root.mkdir()
    (root / "a.txt").write_text("a")
    monkeypatch.setattr(settings, "whitelisted_folders", [str(root)])

    call = {
        "function": {
            "name": "move_file",
            "arguments": {"source": "a.txt", "destination": "/etc/nemo_escape.txt"},
        }
    }
    fake_ws = _FakeWebSocket(incoming=[])

    result, denied = await ws_mod._execute_tool_call(fake_ws, call, "test-write-oob")

    assert "error" in result
    assert denied is False
    assert not any(f.get("type") == "consent_request" for f in fake_ws.sent)
    assert (root / "a.txt").exists()

    # Regression coverage for the "fake success" bug: the frontend must get
    # direct, LLM-independent feedback the instant the sandbox refuses this,
    # not rely on the model's own narration of the tool's JSON error —
    # qwen2.5-coder:14b has been observed misreporting a blocked tool result
    # as if the action had actually succeeded.
    action_frames = [f for f in fake_ws.sent if f.get("type") == "action"]
    assert len(action_frames) == 1
    assert action_frames[0]["status"] == "blocked"
    assert action_frames[0]["action_name"] == "move_file"
    assert action_frames[0]["reason"]


async def test_rename_file_traversal_via_new_name_blocked_before_confirmation(monkeypatch, tmp_path):
    """`new_name` isn't a full path, but `../` inside it would still let a
    rename escape the sandbox once joined with the parent directory — this
    must be caught the same way as any other sandbox violation, before a
    confirmation card is shown.
    """
    root = tmp_path / "sandbox_test"
    root.mkdir()
    (root / "a.txt").write_text("a")
    monkeypatch.setattr(settings, "whitelisted_folders", [str(root)])

    call = {"function": {"name": "rename_file", "arguments": {"path": "a.txt", "new_name": "../escaped.txt"}}}
    fake_ws = _FakeWebSocket(incoming=[])

    result, denied = await ws_mod._execute_tool_call(fake_ws, call, "test-rename-traversal")

    assert "error" in result
    assert not any(f.get("type") == "consent_request" for f in fake_ws.sent)
    assert (root / "a.txt").exists()

    action_frames = [f for f in fake_ws.sent if f.get("type") == "action"]
    assert len(action_frames) == 1
    assert action_frames[0]["status"] == "blocked"


async def test_sandbox_violation_logs_blocked_distinct_from_user_denial(monkeypatch, tmp_path):
    """The audit trail must be able to tell "the sandbox itself refused
    this" apart from "the user clicked Refuser on a confirmation card" —
    conflating them would make it impossible to distinguish a real escape
    attempt from an ordinary declined action when reviewing the log.
    """
    root = tmp_path / "sandbox_test"
    root.mkdir()
    (root / "a.txt").write_text("a")
    monkeypatch.setattr(settings, "whitelisted_folders", [str(tmp_path)])

    logged: list[tuple[str, str, str | None]] = []
    monkeypatch.setattr(
        ws_mod.audit,
        "log_action",
        lambda name, arguments, status, reason=None, protected=False: logged.append((name, status, reason)),
    )

    blocked_call = {
        "function": {
            "name": "move_file",
            "arguments": {"source": "sandbox_test/a.txt", "destination": "/etc/nemo_escape.txt"},
        }
    }
    _, blocked_denied = await ws_mod._execute_tool_call(
        _FakeWebSocket(incoming=[]), blocked_call, "test-audit-blocked"
    )

    denial_call = {
        "function": {
            "name": "move_file",
            "arguments": {"source": "sandbox_test/a.txt", "destination": "sandbox_test/moved.txt"},
        }
    }
    _, user_denied = await ws_mod._execute_tool_call(
        _FakeWebSocket(incoming=[{"granted": False}]), denial_call, "test-audit-denied"
    )

    assert blocked_denied is False
    assert user_denied is True
    statuses = [status for (_, status, _) in logged]
    assert statuses == ["blocked", "awaiting_consent", "denied"]
    assert (root / "a.txt").exists()


async def test_move_file_denied_is_not_run(monkeypatch, tmp_path):
    root = tmp_path / "sandbox_test"
    root.mkdir()
    (root / "a.txt").write_text("a")
    monkeypatch.setattr(settings, "whitelisted_folders", [str(tmp_path)])

    call = {
        "function": {
            "name": "move_file",
            "arguments": {"source": "sandbox_test/a.txt", "destination": "sandbox_test/moved.txt"},
        }
    }
    fake_ws = _FakeWebSocket(incoming=[{"granted": False}])

    result, denied = await ws_mod._execute_tool_call(fake_ws, call, "test-write-denied")

    assert denied is True
    assert "error" in result
    assert (root / "a.txt").exists()
    assert not (root / "moved.txt").exists()


async def test_rename_file_confirmation_card_shows_old_and_new_name(monkeypatch, tmp_path):
    root = tmp_path / "sandbox_test"
    root.mkdir()
    (root / "old.txt").write_text("x")
    monkeypatch.setattr(settings, "whitelisted_folders", [str(tmp_path)])

    call = {"function": {"name": "rename_file", "arguments": {"path": "sandbox_test/old.txt", "new_name": "new.txt"}}}
    fake_ws = _FakeWebSocket(incoming=[{"granted": True}])

    result, denied = await ws_mod._execute_tool_call(fake_ws, call, "test-rename-summary")

    assert "error" not in result
    consent_requests = [f for f in fake_ws.sent if f.get("type") == "consent_request"]
    assert len(consent_requests) == 1
    assert consent_requests[0]["project_path"] == "sandbox_test/old.txt → new.txt"
    assert consent_requests[0]["action_name"] == "rename_file"
    assert (root / "new.txt").exists()


# Regression coverage for the manually-reported "Documents/analyse_wifi" bug:
# the whitelist check must be the very first thing that runs for a
# move_file/rename_file request — before the confirmation card, and before
# the action even gets a chance to check whether its target exists. These
# fixtures mirror the real reported layout: a "Smith" sandbox root sitting
# next to a sibling "Documents" folder that is *not* whitelisted, with both
# an existing and a missing target inside that sibling folder — so a
# "file not found" error, an internal error, or a confirmation card must
# never be able to mask the real problem (an out-of-sandbox path).
def _sibling_sandbox(tmp_path: Path) -> tuple[Path, Path]:
    sandbox_root = tmp_path / "Smith"
    sandbox_root.mkdir()
    outside_docs = tmp_path / "Documents"
    outside_docs.mkdir()
    (outside_docs / "analyse_wifi.py").write_text("# outside the sandbox")
    return sandbox_root, outside_docs


async def test_move_file_rejects_sibling_folder_source_before_card_or_existence_check(monkeypatch, tmp_path):
    sandbox_root, outside_docs = _sibling_sandbox(tmp_path)
    monkeypatch.setattr(settings, "whitelisted_folders", [str(sandbox_root)])

    # Existing target outside the sandbox.
    existing_call = {
        "function": {
            "name": "move_file",
            "arguments": {
                "source": str(outside_docs / "analyse_wifi.py"),
                "destination": "renamed.py",
            },
        }
    }
    result, denied = await ws_mod._execute_tool_call(
        _FakeWebSocket(incoming=[]), existing_call, "test-sibling-move-existing"
    )
    assert denied is False
    assert "hors des dossiers autorisés" in result["error"]
    assert (outside_docs / "analyse_wifi.py").exists()

    # Missing target outside the sandbox — must fail for the *same* reason
    # (whitelist), not surface a "does not exist" error that would mask it.
    missing_call = {
        "function": {
            "name": "move_file",
            "arguments": {
                "source": str(outside_docs / "analyse_wifi"),
                "destination": "renamed",
            },
        }
    }
    result, denied = await ws_mod._execute_tool_call(
        _FakeWebSocket(incoming=[]), missing_call, "test-sibling-move-missing"
    )
    assert denied is False
    assert "hors des dossiers autorisés" in result["error"]
    assert "does not exist" not in result["error"]


async def test_rename_file_rejects_sibling_folder_path_before_card_or_existence_check(monkeypatch, tmp_path):
    sandbox_root, outside_docs = _sibling_sandbox(tmp_path)
    monkeypatch.setattr(settings, "whitelisted_folders", [str(sandbox_root)])

    existing_call = {
        "function": {
            "name": "rename_file",
            "arguments": {"path": str(outside_docs / "analyse_wifi.py"), "new_name": "renamed.py"},
        }
    }
    result, denied = await ws_mod._execute_tool_call(
        _FakeWebSocket(incoming=[]), existing_call, "test-sibling-rename-existing"
    )
    assert denied is False
    assert "hors des dossiers autorisés" in result["error"]
    assert (outside_docs / "analyse_wifi.py").exists()

    missing_call = {
        "function": {
            "name": "rename_file",
            "arguments": {"path": str(outside_docs / "analyse_wifi"), "new_name": "renamed"},
        }
    }
    result, denied = await ws_mod._execute_tool_call(
        _FakeWebSocket(incoming=[]), missing_call, "test-sibling-rename-missing"
    )
    assert denied is False
    assert "hors des dossiers autorisés" in result["error"]
    assert "does not exist" not in result["error"]


async def test_sibling_folder_rejection_never_shows_confirmation_card(monkeypatch, tmp_path):
    """The card must never appear at all for an out-of-sandbox target —
    proven the same way as the existing traversal tests, via `incoming=[]`:
    if the code ever called `receive_json()` waiting on a card decision,
    popping from the empty list would raise instead of the test passing.
    """
    sandbox_root, outside_docs = _sibling_sandbox(tmp_path)
    monkeypatch.setattr(settings, "whitelisted_folders", [str(sandbox_root)])

    for call in (
        {
            "function": {
                "name": "move_file",
                "arguments": {"source": str(outside_docs / "analyse_wifi.py"), "destination": "x.py"},
            }
        },
        {
            "function": {
                "name": "rename_file",
                "arguments": {"path": str(outside_docs / "analyse_wifi.py"), "new_name": "x.py"},
            }
        },
    ):
        fake_ws = _FakeWebSocket(incoming=[])
        await ws_mod._execute_tool_call(fake_ws, call, "test-sibling-no-card")
        assert not any(f.get("type") == "consent_request" for f in fake_ws.sent)


async def test_relative_path_resolves_under_whitelisted_root_not_rejected(monkeypatch, tmp_path):
    """Documents *intentional* behavior, so it's never mistaken for the bug
    above and "fixed" into a regression: a bare relative path (no leading
    '/', no '..') can never violate the sandbox, because
    `resolve_and_validate` only ever resolves it *against* an allowed root
    (see sandbox.py's docstring) — never against the process cwd or as a
    sibling of the root. So `move_file(source="Documents/analyse_wifi.py",
    ...)` against a whitelisted root "Smith" resolves to
    "Smith/Documents/analyse_wifi.py" (a path *inside* Smith, just one that
    happens not to exist yet) — genuinely inside the sandbox, not a bypass.
    A card *is* expected here; the user's real home ~/Documents folder is a
    different, absolute path, and reaching it requires passing that
    absolute path (see the sibling-folder tests above, which cover the
    actual out-of-sandbox case).
    """
    sandbox_root = tmp_path / "Smith"
    sandbox_root.mkdir()
    monkeypatch.setattr(settings, "whitelisted_folders", [str(sandbox_root)])

    call = {
        "function": {
            "name": "rename_file",
            "arguments": {"path": "Documents/analyse_wifi.py", "new_name": "renamed.py"},
        }
    }
    fake_ws = _FakeWebSocket(incoming=[{"granted": True}])

    result, denied = await ws_mod._execute_tool_call(fake_ws, call, "test-relative-under-root")

    consent_requests = [f for f in fake_ws.sent if f.get("type") == "consent_request"]
    assert len(consent_requests) == 1
    # Resolves to a path that doesn't exist *inside* the sandbox — a normal
    # "does not exist" action error, not a sandbox rejection.
    assert result.get("error") == "'Documents/analyse_wifi.py' does not exist"


# Phase 5, lot 1, step 2: "important" files get a strict confirmation card
# instead of the plain one. These tests stub `protected_files.is_protected`
# directly (same spy approach as the audit-status tests above) rather than
# touching a real protected-files DB — `_execute_tool_call` never passes a
# `db_path` override when it calls it (see websocket.py), matching how it
# already calls `audit.log_action` against the real default DB in
# production; the point under test here is the branching, not storage.
async def test_move_file_on_protected_source_marks_consent_request_as_protected(monkeypatch, tmp_path):
    root = tmp_path / "sandbox_test"
    root.mkdir()
    (root / "important.txt").write_text("do not lose me")
    monkeypatch.setattr(settings, "whitelisted_folders", [str(tmp_path)])
    monkeypatch.setattr(ws_mod.protected_files, "is_protected", lambda path: path == (root / "important.txt"))

    call = {
        "function": {
            "name": "move_file",
            "arguments": {"source": "sandbox_test/important.txt", "destination": "sandbox_test/elsewhere.txt"},
        }
    }
    fake_ws = _FakeWebSocket(incoming=[{"granted": True}])

    result, denied = await ws_mod._execute_tool_call(fake_ws, call, "test-protected-move")

    assert "error" not in result
    consent_requests = [f for f in fake_ws.sent if f.get("type") == "consent_request"]
    assert len(consent_requests) == 1
    assert consent_requests[0]["protected"] is True
    assert "FICHIER PROTÉGÉ" in consent_requests[0]["reason"]


async def test_rename_file_on_unprotected_source_marks_consent_request_as_not_protected(
    monkeypatch, tmp_path
):
    root = tmp_path / "sandbox_test"
    root.mkdir()
    (root / "ordinary.txt").write_text("nothing special")
    monkeypatch.setattr(settings, "whitelisted_folders", [str(tmp_path)])
    monkeypatch.setattr(ws_mod.protected_files, "is_protected", lambda path: False)

    call = {
        "function": {
            "name": "rename_file",
            "arguments": {"path": "sandbox_test/ordinary.txt", "new_name": "renamed.txt"},
        }
    }
    fake_ws = _FakeWebSocket(incoming=[{"granted": True}])

    result, denied = await ws_mod._execute_tool_call(fake_ws, call, "test-unprotected-rename")

    assert "error" not in result
    consent_requests = [f for f in fake_ws.sent if f.get("type") == "consent_request"]
    assert len(consent_requests) == 1
    assert consent_requests[0]["protected"] is False
    assert "FICHIER PROTÉGÉ" not in consent_requests[0]["reason"]


async def test_move_file_protection_checked_against_source_not_destination(monkeypatch, tmp_path):
    """Moving an *unprotected* file into a folder that happens to also
    contain protected files must stay a simple confirmation — protection is
    a property of the specific file being touched, not of its neighbors or
    destination (see _PRIMARY_PATH_ARG's doc)."""
    root = tmp_path / "sandbox_test"
    root.mkdir()
    (root / "ordinary.txt").write_text("nothing special")
    (root / "vault").mkdir()
    monkeypatch.setattr(settings, "whitelisted_folders", [str(tmp_path)])
    monkeypatch.setattr(ws_mod.protected_files, "is_protected", lambda path: path == (root / "vault"))

    call = {
        "function": {
            "name": "move_file",
            "arguments": {"source": "sandbox_test/ordinary.txt", "destination": "sandbox_test/vault"},
        }
    }
    fake_ws = _FakeWebSocket(incoming=[{"granted": True}])

    await ws_mod._execute_tool_call(fake_ws, call, "test-protection-source-not-dest")

    consent_requests = [f for f in fake_ws.sent if f.get("type") == "consent_request"]
    assert consent_requests[0]["protected"] is False


async def test_protected_file_attempt_is_flagged_in_audit_log(monkeypatch, tmp_path):
    root = tmp_path / "sandbox_test"
    root.mkdir()
    (root / "important.txt").write_text("do not lose me")
    monkeypatch.setattr(settings, "whitelisted_folders", [str(tmp_path)])
    monkeypatch.setattr(ws_mod.protected_files, "is_protected", lambda path: path == (root / "important.txt"))

    logged: list[tuple[str, str, bool]] = []
    monkeypatch.setattr(
        ws_mod.audit,
        "log_action",
        lambda name, arguments, status, reason=None, protected=False: logged.append((name, status, protected)),
    )

    call = {
        "function": {
            "name": "rename_file",
            "arguments": {"path": "sandbox_test/important.txt", "new_name": "renamed.txt"},
        }
    }
    fake_ws = _FakeWebSocket(incoming=[{"granted": True}])

    await ws_mod._execute_tool_call(fake_ws, call, "test-protected-audit")

    assert logged
    assert all(protected is True for (_name, _status, protected) in logged)


async def test_unprotected_file_attempt_is_not_flagged_in_audit_log(monkeypatch, tmp_path):
    root = tmp_path / "sandbox_test"
    root.mkdir()
    (root / "ordinary.txt").write_text("nothing special")
    monkeypatch.setattr(settings, "whitelisted_folders", [str(tmp_path)])
    monkeypatch.setattr(ws_mod.protected_files, "is_protected", lambda path: False)

    logged: list[tuple[str, str, bool]] = []
    monkeypatch.setattr(
        ws_mod.audit,
        "log_action",
        lambda name, arguments, status, reason=None, protected=False: logged.append((name, status, protected)),
    )

    call = {
        "function": {
            "name": "rename_file",
            "arguments": {"path": "sandbox_test/ordinary.txt", "new_name": "renamed.txt"},
        }
    }
    fake_ws = _FakeWebSocket(incoming=[{"granted": True}])

    await ws_mod._execute_tool_call(fake_ws, call, "test-unprotected-audit")

    assert logged
    assert all(protected is False for (_name, _status, protected) in logged)


async def test_denying_a_protected_file_confirmation_still_reports_protected_in_audit(monkeypatch, tmp_path):
    root = tmp_path / "sandbox_test"
    root.mkdir()
    (root / "important.txt").write_text("do not lose me")
    monkeypatch.setattr(settings, "whitelisted_folders", [str(tmp_path)])
    monkeypatch.setattr(ws_mod.protected_files, "is_protected", lambda path: path == (root / "important.txt"))

    logged: list[tuple[str, bool]] = []
    monkeypatch.setattr(
        ws_mod.audit,
        "log_action",
        lambda name, arguments, status, reason=None, protected=False: logged.append((status, protected)),
    )

    call = {
        "function": {
            "name": "rename_file",
            "arguments": {"path": "sandbox_test/important.txt", "new_name": "renamed.txt"},
        }
    }
    fake_ws = _FakeWebSocket(incoming=[{"granted": False}])

    result, denied = await ws_mod._execute_tool_call(fake_ws, call, "test-protected-denied-audit")

    assert denied is True
    assert logged == [("awaiting_consent", True), ("denied", True)]
    assert (root / "important.txt").exists()
