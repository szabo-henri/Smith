from pathlib import Path

from pydantic_settings import BaseSettings, SettingsConfigDict

# Outside the repo entirely (XDG data dir) — same directory as
# actions/audit.py's DEFAULT_DB_PATH, so all of JARVIS's local state lives
# in one place without anything to gitignore.
_JARVIS_DATA_DIR = Path.home() / ".local" / "share" / "jarvis"


class Settings(BaseSettings):
    """Central config, overridable via env vars prefixed JARVIS_ or a .env file."""

    model_config = SettingsConfigDict(env_prefix="JARVIS_", env_file=".env", extra="ignore")

    host: str = "127.0.0.1"
    port: int = 8000

    # Accepted "Host" header names, see security.py.
    allowed_hosts: list[str] = ["127.0.0.1", "localhost", "::1"]

    ollama_url: str = "http://localhost:11434"

    # Filesystem sandboxing: every path an action touches must resolve inside
    # one of these. Extend the list as more folders get whitelisted.
    whitelisted_folders: list[str] = ["~/Documents/Smith"]

    # Phase 3 (long-term memory / knowledge graph). Separate from the chat
    # models in llm/models_registry.py — extraction is a batch job, never run
    # during a live conversation, so it's free to use a model tuned for
    # structured JSON output rather than for chatting.
    #
    # "hermes2-pro" (as originally proposed) isn't a real Ollama library tag
    # — `ollama pull hermes2-pro` fails with "pull model manifest: file does
    # not exist". "hermes3" *is* a valid tag but isn't pulled on this machine
    # (a ~4.7GB download) and pulling it wasn't something to do unprompted.
    # Defaulting to qwen2.5-coder:14b: already pulled here, and it's the
    # model this project already leans on for structured/JSON-shaped output
    # (see llm/ollama_client.py's disguised-tool-call handling). Run `ollama
    # pull hermes3` and set JARVIS_EXTRACTION_MODEL=hermes3 to switch.
    extraction_model: str = "qwen2.5-coder:14b"
    memory_db_path: Path = _JARVIS_DATA_DIR / "jarvis_memory.db"
    chroma_persist_dir: Path = _JARVIS_DATA_DIR / "chroma"
    chroma_entities_collection: str = "jarvis_entities"

    # Phase 4 (voice / STT). faster-whisper model size: "small" is faster and
    # lighter on VRAM but noticeably worse on French; "medium" is the
    # accuracy/latency balance point on the RTX 5080 laptop GPU this project
    # targets. Bump to "large-v3" if accuracy still isn't good enough, or
    # drop to "small" if first-response latency matters more than accuracy.
    stt_model_size: str = "medium"
    stt_device: str = "cuda"
    stt_compute_type: str = "float16"
    stt_language: str = "fr"

    # Phase 4 (voice / TTS). XTTS-v2 (coqui-tts) — "Damien Black" is one of
    # its ~58 built-in speaker latents (no voice cloning/reference audio
    # involved): male, and "Damien" is itself a French first name, confirmed
    # generating correctly in French during manual testing (along with other
    # male candidates: "Viktor Menelaos", "Andrew Chipper", "Xavier
    # Hayasaka" — all functionally fine, "Damien Black" picked for the
    # closest name-to-language fit, not a measured audio-quality difference).
    # Swap to any other name from `TTS("tts_models/multilingual/multi-dataset/xtts_v2").speakers`
    # to change the voice.
    tts_device: str = "cuda"
    tts_language: str = "fr"
    tts_speaker: str = "Damien Black"


settings = Settings()
