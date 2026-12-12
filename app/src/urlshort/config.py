"""Settings, read from environment variables."""

import os
from dataclasses import dataclass, field

from psycopg.conninfo import make_conninfo


@dataclass(frozen=True)
class Settings:
    database_url: str = field(repr=False)  # contains the password
    base_url: str
    db_pool_max: int
    log_level: str
    chaos_latency_ms: int
    chaos_error_rate: float

    @classmethod
    def from_env(cls) -> "Settings":
        env = os.environ
        settings = cls(
            database_url=env.get("DATABASE_URL")
            or make_conninfo(
                host=env.get("DB_HOST", "localhost"),
                port=env.get("DB_PORT", "5432"),
                dbname=env.get("DB_NAME", "urlshort"),
                user=env.get("DB_USER", "urlshort"),
                password=env.get("DB_PASSWORD", ""),
            ),
            base_url=env.get("BASE_URL", "http://localhost:8000").rstrip("/"),
            db_pool_max=int(env.get("DB_POOL_MAX", "10")),
            log_level=env.get("LOG_LEVEL", "INFO").upper(),
            chaos_latency_ms=int(env.get("CHAOS_LATENCY_MS", "0")),
            chaos_error_rate=float(env.get("CHAOS_ERROR_RATE", "0")),
        )
        if settings.chaos_latency_ms < 0:
            raise ValueError("CHAOS_LATENCY_MS must not be negative")
        if not 0 <= settings.chaos_error_rate <= 1:
            raise ValueError("CHAOS_ERROR_RATE must be between 0 and 1")
        return settings
