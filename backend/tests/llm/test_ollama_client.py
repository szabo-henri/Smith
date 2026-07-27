import json

from jarvis_backend.llm.ollama_client import TextChunk, ToolCallsChunk, stream_chat


class _FakeStreamContext:
    def __init__(self, lines: list[str]) -> None:
        self._lines = lines

    async def __aenter__(self) -> "_FakeStreamContext":
        return self

    async def __aexit__(self, *exc_info: object) -> bool:
        return False

    def raise_for_status(self) -> None:
        pass

    async def aiter_lines(self):
        for line in self._lines:
            yield line


def _fake_async_client(lines: list[str]):
    class _FakeAsyncClient:
        def __init__(self, *args: object, **kwargs: object) -> None:
            pass

        async def __aenter__(self) -> "_FakeAsyncClient":
            return self

        async def __aexit__(self, *exc_info: object) -> bool:
            return False

        def stream(self, method: str, url: str, json: dict | None = None):
            return _FakeStreamContext(lines)

    return _FakeAsyncClient


def _content_lines(text: str, chunk_size: int = 3) -> list[str]:
    """Splits `text` into small pieces and wraps each as a non-tool-call
    Ollama streaming line, simulating token-by-token delivery, plus a final
    `done: true` line — mirrors real Ollama /api/chat streaming output.
    """
    pieces = [text[i : i + chunk_size] for i in range(0, len(text), chunk_size)] or [""]
    lines = [
        json.dumps({"message": {"role": "assistant", "content": piece}, "done": False})
        for piece in pieces
    ]
    lines.append(json.dumps({"message": {"role": "assistant", "content": ""}, "done": True}))
    return lines


async def _run(monkeypatch, lines: list[str]):
    monkeypatch.setattr(
        "jarvis_backend.llm.ollama_client.httpx.AsyncClient", _fake_async_client(lines)
    )
    return [
        chunk
        async for chunk in stream_chat([{"role": "user", "content": "hi"}], "qwen2.5-coder:14b")
    ]


async def test_disguised_function_call_streamed_as_text_is_detected(monkeypatch):
    # Exact bug scenario: qwen2.5-coder:14b streams the function call as
    # plain text instead of populating message.tool_calls.
    disguised = json.dumps({"name": "list_directory", "arguments": {"path": "backend"}})
    results = await _run(monkeypatch, _content_lines(disguised))

    assert len(results) == 1
    assert isinstance(results[0], ToolCallsChunk)
    call = results[0].tool_calls[0]
    assert call["function"]["name"] == "list_directory"
    assert call["function"]["arguments"] == {"path": "backend"}
    # No raw JSON must have leaked out as a TextChunk anywhere.
    assert not any(isinstance(r, TextChunk) for r in results)


async def test_fenced_disguised_function_call_is_detected(monkeypatch):
    # Same bug, different disguise: observed on later turns of a
    # conversation that already contains a prior tool-call round-trip,
    # qwen2.5-coder:14b wraps the disguised call in a Markdown code fence
    # instead of emitting it bare. Must be caught the same way, not streamed
    # through as if it were the final answer.
    disguised = json.dumps({"name": "read_file", "arguments": {"path": "backend/pyproject.toml"}})
    fenced = f"```json\n{disguised}\n```"
    results = await _run(monkeypatch, _content_lines(fenced))

    assert len(results) == 1
    assert isinstance(results[0], ToolCallsChunk)
    call = results[0].tool_calls[0]
    assert call["function"]["name"] == "read_file"
    assert call["function"]["arguments"] == {"path": "backend/pyproject.toml"}
    assert not any(isinstance(r, TextChunk) for r in results)


async def test_fenced_genuine_code_answer_falls_back_to_text(monkeypatch):
    # A real code-only answer that happens to start with a fence (no tool
    # call shape inside it) must still reach the caller as text, just
    # without progressive streaming (same trade-off as the bare-JSON case).
    code = "```python\nprint('hello')\n```"
    results = await _run(monkeypatch, _content_lines(code))

    assert len(results) == 1
    assert isinstance(results[0], TextChunk)
    assert results[0].content == code


async def test_normal_text_response_still_streams_as_text(monkeypatch):
    text = "Voici la liste des fichiers que vous avez demandée."
    results = await _run(monkeypatch, _content_lines(text))

    assert all(isinstance(chunk, TextChunk) for chunk in results)
    assert "".join(chunk.content for chunk in results) == text
    # Early-detected as text (doesn't start with '{'): streams progressively,
    # i.e. as more than one chunk given our small chunk_size.
    assert len(results) > 1


async def test_structured_tool_calls_field_still_works(monkeypatch):
    structured_call = [{"function": {"name": "read_file", "arguments": {"path": "README.md"}}}]
    lines = [
        json.dumps(
            {
                "message": {"role": "assistant", "content": "", "tool_calls": structured_call},
                "done": False,
            }
        ),
    ]

    results = await _run(monkeypatch, lines)

    assert len(results) == 1
    assert isinstance(results[0], ToolCallsChunk)
    assert results[0].tool_calls == structured_call


async def test_text_starting_with_brace_that_is_not_json_falls_back_to_text(monkeypatch):
    text = "{note} Ceci ressemble un peu à du JSON mais n'en est pas."
    results = await _run(monkeypatch, _content_lines(text))

    assert all(isinstance(chunk, TextChunk) for chunk in results)
    assert "".join(chunk.content for chunk in results) == text


async def test_valid_json_without_tool_call_shape_falls_back_to_text(monkeypatch):
    text = '{"foo": "bar"}'
    results = await _run(monkeypatch, _content_lines(text))

    assert len(results) == 1
    assert isinstance(results[0], TextChunk)
    assert results[0].content == text
