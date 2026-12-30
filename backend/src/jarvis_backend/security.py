"""Keeps web pages away from the local API.

Listening on 127.0.0.1 is not enough on its own: any page open in the user's
browser can reach a local server, and WebSockets are not covered by CORS. A
page could otherwise chat with the assistant and answer its consent requests.

Two checks, applied to both HTTP and WebSocket requests:

* no ``Origin`` header: browsers always send one on WebSocket handshakes and
  cross-origin writes, the desktop app never does;
* a known ``Host`` header, which blocks DNS rebinding.

This does not protect against other programs running on the same machine.
"""

from starlette.types import ASGIApp, Receive, Scope, Send

from jarvis_backend.config import settings


class LocalClientOnlyMiddleware:
    def __init__(self, app: ASGIApp) -> None:
        self.app = app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] not in ("http", "websocket") or _is_allowed(scope):
            await self.app(scope, receive, send)
            return

        if scope["type"] == "websocket":
            # Closing before "accept" makes the server refuse the handshake.
            await send({"type": "websocket.close", "code": 1008})
            return

        await send({"type": "http.response.start", "status": 403, "headers": []})
        await send({"type": "http.response.body", "body": b"Forbidden"})


def _is_allowed(scope: Scope) -> bool:
    headers = dict(scope["headers"])
    if b"origin" in headers:
        return False
    host = headers.get(b"host", b"").decode("latin-1")
    if host.startswith("["):  # IPv6 literal, e.g. [::1]:8000
        name = host[1:].split("]")[0]
    else:
        name = host.split(":")[0]
    return name in settings.allowed_hosts
