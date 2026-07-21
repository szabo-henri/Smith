import json
from collections.abc import AsyncIterator

import httpx

from jarvis_backend.config import settings


async def stream_chat(messages: list[dict]) -> AsyncIterator[str]:
    """Stream a chat completion from the local Ollama server, token by token."""
    payload = {
        "model": settings.ollama_model,
        "messages": messages,
        "stream": True,
    }

    async with httpx.AsyncClient(base_url=settings.ollama_url, timeout=None) as client:
        async with client.stream("POST", "/api/chat", json=payload) as response:
            response.raise_for_status()
            async for line in response.aiter_lines():
                if not line:
                    continue
                chunk = json.loads(line)
                content = chunk.get("message", {}).get("content", "")
                if content:
                    yield content
                if chunk.get("done"):
                    break
