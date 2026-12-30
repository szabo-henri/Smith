from fastapi import FastAPI

from jarvis_backend.api.memory import router as memory_router
from jarvis_backend.api.protected_files import router as protected_files_router
from jarvis_backend.api.routes import router as http_router
from jarvis_backend.api.tts import router as tts_router
from jarvis_backend.api.voice import router as voice_router
from jarvis_backend.api.websocket import router as ws_router
from jarvis_backend.security import LocalClientOnlyMiddleware

app = FastAPI(title="Nemo Backend")
app.add_middleware(LocalClientOnlyMiddleware)
app.include_router(http_router)
app.include_router(ws_router)
app.include_router(memory_router)
app.include_router(voice_router)
app.include_router(tts_router)
app.include_router(protected_files_router)
