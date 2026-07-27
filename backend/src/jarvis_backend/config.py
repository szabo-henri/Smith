from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Central config, overridable via env vars prefixed JARVIS_ or a .env file."""

    model_config = SettingsConfigDict(env_prefix="JARVIS_", env_file=".env", extra="ignore")

    host: str = "127.0.0.1"
    port: int = 8000

    ollama_url: str = "http://localhost:11434"

    # Filesystem sandboxing: every path an action touches must resolve inside
    # one of these. Extend the list as more folders get whitelisted.
    whitelisted_folders: list[str] = ["~/Documents/Smith"]


settings = Settings()
