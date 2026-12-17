from functools import lru_cache
from pathlib import Path

from pydantic_settings import BaseSettings, SettingsConfigDict

API_DIR = Path(__file__).resolve().parent.parent


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=API_DIR / ".env", extra="ignore")

    livekit_url: str = ""
    livekit_api_key: str = ""
    livekit_api_secret: str = ""

    master_key: str = ""

    firebase_project_id: str = "empathos-b9b6e"
    firebase_credentials: str = "./serviceAccount.json"

    cors_origins: str = "http://localhost:5173"

    # Credential uploads (design doc v2, section 6: files up to 3 MB, chunks up to 900 KB)
    max_upload_bytes: int = 3 * 1024 * 1024
    chunk_bytes: int = 900 * 1024

    # Journal topics (section 3.9): Gemini, called from the backend only. Models are
    # tried in order when one is overloaded (newer models often answer 503).
    gemini_api_key: str = ""
    gemini_models: str = "gemini-3.5-flash-lite,gemini-3.8-flash"
    journal_sweep_minutes: int = 5

    # Journal voice entries: live speech to text with Deepgram (Nova-3), relayed by the
    # backend so the key never reaches the app. Empty: voice entry says it's unavailable.
    deepgram_api_key: str = ""

    # Reads (GET) reuse a token's sign-in check and account document for this long
    # instead of asking Google again; writes always check afresh. 0 turns it off.
    auth_cache_seconds: int = 60

    # Protection for every route (app/protect.py). The limit is per address; people on the
    # same Wi-Fi share one, so it is far above normal use.
    rate_limits: bool = True
    requests_per_minute: int = 600
    max_request_bytes: int = 10 * 1024 * 1024  # the largest real one: five photos for a writing prompt
    api_docs: bool = False  # API_DOCS=true shows /docs, the list of every endpoint

    # TOTP lockout
    mfa_max_failures: int = 5
    mfa_lock_minutes: int = 5

    @property
    def cors_origin_list(self) -> list[str]:
        return [o.strip() for o in self.cors_origins.split(",") if o.strip()]

    @property
    def gemini_model_list(self) -> list[str]:
        return [m.strip() for m in self.gemini_models.split(",") if m.strip()]

    @property
    def credentials_path(self) -> Path:
        p = Path(self.firebase_credentials)
        return p if p.is_absolute() else (API_DIR / p).resolve()


@lru_cache
def get_settings() -> Settings:
    return Settings()
