import json
import logging
from collections.abc import AsyncIterator
from dataclasses import dataclass
from typing import Any

import httpx

from jarvis_backend.config import settings

logger = logging.getLogger(__name__)


@dataclass
class TextChunk:
    content: str


@dataclass
class ToolCallsChunk:
    tool_calls: list[dict[str, Any]]


def _as_tool_call(text: str) -> dict[str, Any] | None:
    """Checks whether `text` is a complete `{"name": ..., "arguments": {...}}`
    object — the shape some models (observed: qwen2.5-coder:14b) emit as
    plain streamed text instead of populating the structured `tool_calls`
    field, even when `tools` was passed in the request. Returns a tool-call
    entry shaped like Ollama's real `message.tool_calls` items (so callers
    don't need to care which path it came from), or None if `text` isn't
    that — including if it's merely valid JSON that isn't a function call,
    e.g. a coincidental `{"foo": "bar"}` in an ordinary answer.
    """
    try:
        parsed = json.loads(text)
    except json.JSONDecodeError:
        return None

    if not isinstance(parsed, dict):
        return None
    name = parsed.get("name")
    if not isinstance(name, str) or not name:
        return None
    arguments = parsed.get("arguments", {})
    if not isinstance(arguments, dict):
        return None

    return {"function": {"name": name, "arguments": arguments}}


async def stream_chat(
    messages: list[dict], model: str, tools: list[dict] | None = None
) -> AsyncIterator[TextChunk | ToolCallsChunk]:
    """Stream a chat completion from the local Ollama server.

    Yields [TextChunk]s as the reply streams in, or a single [ToolCallsChunk]
    if the model calls a function. There are two ways a tool call can show
    up: the structured `message.tool_calls` field (checked per-chunk, as
    before), or — for models that don't populate that field correctly even
    when `tools` was supplied — the call disguised as streamed plain text,
    e.g. `{"name": "list_directory", "arguments": {"path": "backend"}}`.

    That JSON is only valid once complete, so content is buffered rather
    than streamed live *as long as it still looks like it could be one* (i.e.
    starts with '{'). The moment buffered content is confirmed to not start
    with '{', it's flushed and everything after streams normally — so a
    disguised call costs no live-streaming for that turn, but a normal reply
    is unaffected. Either way, raw tool-call JSON is never forwarded to the
    caller as text.
    """
    payload: dict[str, Any] = {"model": model, "messages": messages, "stream": True}
    if tools:
        payload["tools"] = tools

    async with httpx.AsyncClient(base_url=settings.ollama_url, timeout=None) as client:
        async with client.stream("POST", "/api/chat", json=payload) as response:
            response.raise_for_status()

            buffered = ""
            streaming_as_text = False

            async for line in response.aiter_lines():
                if not line:
                    continue
                logger.debug("ollama raw line: %s", line)
                chunk = json.loads(line)
                message = chunk.get("message", {})

                tool_calls = message.get("tool_calls")
                if tool_calls:
                    yield ToolCallsChunk(tool_calls)
                    return

                content = message.get("content", "")
                if content:
                    if streaming_as_text:
                        yield TextChunk(content)
                    else:
                        buffered += content
                        stripped = buffered.lstrip()
                        if stripped and not stripped.startswith("{"):
                            streaming_as_text = True
                            yield TextChunk(buffered)
                            buffered = ""

                if chunk.get("done"):
                    break

            if buffered and not streaming_as_text:
                disguised = _as_tool_call(buffered.strip())
                if disguised is not None:
                    yield ToolCallsChunk([disguised])
                else:
                    yield TextChunk(buffered)
