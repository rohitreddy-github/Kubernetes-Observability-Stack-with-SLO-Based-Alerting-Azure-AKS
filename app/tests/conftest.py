import os
import sys
from pathlib import Path

import psycopg
import pytest
from fastapi.testclient import TestClient

sys.path.insert(0, str(Path(__file__).parent.parent / "src"))

TEST_DATABASE_URL = os.environ.get(
    "DATABASE_URL", "postgresql://urlshort:urlshort@localhost:5432/urlshort"
)


@pytest.fixture
def make_app(monkeypatch):
    """Build an app from env vars, the same way it is configured in production."""

    def _make_app(**env):
        monkeypatch.setenv("DATABASE_URL", TEST_DATABASE_URL)
        for name, value in env.items():
            monkeypatch.setenv(name, value)
        from urlshort.main import create_app

        return create_app()

    return _make_app


@pytest.fixture
def client(make_app):
    """Client for a fully started app. Skips if Postgres is not running."""
    try:
        psycopg.connect(TEST_DATABASE_URL, connect_timeout=2).close()
    except psycopg.OperationalError:
        pytest.skip("Postgres is unreachable; run: docker compose up -d --wait postgres")
    with TestClient(make_app(), follow_redirects=False) as c:
        yield c


@pytest.fixture
def offline_client(make_app):
    """Build a client without running startup, so no database is needed."""

    def _offline_client(**env):
        return TestClient(make_app(**env), raise_server_exceptions=False)

    return _offline_client
