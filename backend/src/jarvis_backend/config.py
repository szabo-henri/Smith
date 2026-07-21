from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Central config, overridable via env vars prefixed JARVIS_ or a .env file."""

    model_config = SettingsConfigDict(env_prefix="JARVIS_", env_file=".env", extra="ignore")

    host: str = "127.0.0.1"
    port: int = 8000

    ollama_url: str = "http://localhost:11434"
    ollama_model: str = "qwen2.5-coder:14b"

    # Phase 2+: filesystem sandboxing. Empty by default, unused until actions land.
    whitelisted_folders: list[str] = []


settings = Settings()
