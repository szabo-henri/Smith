import httpx
from fastapi import APIRouter

from jarvis_backend.config import settings

router = APIRouter()

# Short timeout: this is a UI status indicator polled repeatedly (see
# frontend's header voyant), not a request that should ever make the caller
# wait noticeably — a slow/hanging Ollama should read as "disconnected"
# quickly, not stall the health check itself.
_OLLAMA_PING_TIMEOUT = 1.5


@router.get("/health")
async def health() -> dict[str, str]:
    return {"status": "ok", "ollama": await _ollama_status()}


async def _ollama_status() -> str:
    """"connected" / "disconnected" — pings Ollama's own root endpoint
    (lightest possible request, no model listing) rather than assuming
    reachability from the backend's own liveness.
    """
    try:
        async with httpx.AsyncClient(timeout=_OLLAMA_PING_TIMEOUT) as client:
            response = await client.get(settings.ollama_url)
            return "connected" if response.status_code == 200 else "disconnected"
    except httpx.HTTPError:
        return "disconnected"
