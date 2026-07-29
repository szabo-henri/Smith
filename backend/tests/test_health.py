from jarvis_backend.api import routes


async def test_health_reports_ollama_connected(client, monkeypatch):
    # Stubbed rather than hitting a real Ollama instance — the test suite
    # never depends on one being up (see CLAUDE.md).
    async def fake_connected() -> str:
        return "connected"

    monkeypatch.setattr(routes, "_ollama_status", fake_connected)

    response = await client.get("/health")
    assert response.status_code == 200
    assert response.json() == {"status": "ok", "ollama": "connected"}


async def test_health_reports_ollama_disconnected(client, monkeypatch):
    async def fake_disconnected() -> str:
        return "disconnected"

    monkeypatch.setattr(routes, "_ollama_status", fake_disconnected)

    response = await client.get("/health")
    assert response.status_code == 200
    assert response.json() == {"status": "ok", "ollama": "disconnected"}
