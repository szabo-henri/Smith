from fastapi import FastAPI

from jarvis_backend.api.memory import router as memory_router
from jarvis_backend.api.routes import router as http_router
from jarvis_backend.api.websocket import router as ws_router

app = FastAPI(title="JARVIS Backend")
app.include_router(http_router)
app.include_router(ws_router)
app.include_router(memory_router)
