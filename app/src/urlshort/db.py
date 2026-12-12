"""Postgres access: connection pool, schema creation and queries."""

import logging
import time

import psycopg
from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool

from .metrics import observe_query

log = logging.getLogger("urlshort.db")

STARTUP_TIMEOUT_S = 30
POOL_TIMEOUT_S = 2  # fail fast when the database is down, instead of queueing requests

SCHEMA = """
CREATE TABLE IF NOT EXISTS urls (
  id          BIGSERIAL PRIMARY KEY,
  code        VARCHAR(16) NOT NULL UNIQUE,
  target_url  TEXT        NOT NULL,
  hits        BIGINT      NOT NULL DEFAULT 0,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
)
"""


class Database:
    def __init__(self, conninfo: str, pool_max: int):
        self.pool = ConnectionPool(
            conninfo,
            min_size=1,
            max_size=pool_max,
            open=False,
            timeout=POOL_TIMEOUT_S,
            # Give up on a reconnect after 10 s, so the next request starts a new
            # attempt. The default backs off for minutes and would slow recovery.
            reconnect_timeout=10,
            kwargs={
                "autocommit": True,  # every query is a single statement
                "connect_timeout": 3,
                "tcp_user_timeout": 3000,  # ms; notice a Postgres pod that vanished
            },
        )

    def start(self) -> None:
        """Open the pool and create the schema, retrying while Postgres starts up."""
        self.pool.open()
        deadline = time.monotonic() + STARTUP_TIMEOUT_S
        delay = 0.5
        while True:
            try:
                with self.pool.connection() as conn:
                    conn.execute(SCHEMA)
                return
            except psycopg.Error as exc:
                if time.monotonic() + delay > deadline:
                    self.pool.close()
                    raise
                log.warning("database not ready, retrying in %.1fs: %s", delay, exc)
                time.sleep(delay)
                delay = min(delay * 2, 5)

    def close(self) -> None:
        self.pool.close()

    def insert_url(self, code: str, target_url: str) -> bool:
        """Insert a URL. Returns False if the code is already taken."""
        with observe_query("insert_url"), self.pool.connection() as conn:
            cur = conn.execute(
                "INSERT INTO urls (code, target_url) VALUES (%s, %s) ON CONFLICT (code) DO NOTHING",
                (code, target_url),
            )
            return cur.rowcount == 1

    def resolve_code(self, code: str) -> str | None:
        """Return the target URL and count the hit in one atomic statement."""
        with observe_query("resolve_code"), self.pool.connection() as conn:
            row = conn.execute(
                "UPDATE urls SET hits = hits + 1 WHERE code = %s RETURNING target_url", (code,)
            ).fetchone()
            return row[0] if row else None

    def get_stats(self, code: str) -> dict | None:
        with observe_query("get_stats"), self.pool.connection() as conn:
            cur = conn.cursor(row_factory=dict_row)
            cur.execute("SELECT target_url, hits, created_at FROM urls WHERE code = %s", (code,))
            return cur.fetchone()

    def ping(self) -> None:
        with observe_query("readiness"), self.pool.connection(timeout=1) as conn:
            conn.execute("SELECT 1")
