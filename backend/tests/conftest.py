import pytest
from httpx import ASGITransport, AsyncClient

from jarvis_backend.config import settings
from jarvis_backend.main import app


@pytest.fixture(autouse=True)
def allow_test_hosts(monkeypatch) -> None:
    """The test clients send their own Host names, see security.py."""
    monkeypatch.setattr(settings, "allowed_hosts", [*settings.allowed_hosts, "test", "testserver"])


@pytest.fixture
async def client() -> AsyncClient:
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as ac:
        yield ac
