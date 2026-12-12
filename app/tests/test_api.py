import psycopg
import pytest
from fastapi.testclient import TestClient

TARGET = "https://example.com/some/path?q=1"


def create(client, url=TARGET):
    response = client.post("/api/v1/urls", json={"url": url})
    assert response.status_code == 201, response.text
    return response.json()


def test_create_returns_code_and_short_url(client):
    body = create(client)
    assert set(body) == {"code", "short_url", "target_url"}
    assert len(body["code"]) == 7
    assert body["short_url"].endswith("/" + body["code"])
    assert body["target_url"] == TARGET


def test_redirect_goes_to_target(client):
    response = client.get("/" + create(client)["code"])
    assert response.status_code == 302
    assert response.headers["location"] == TARGET


def test_each_redirect_increments_hits(client):
    code = create(client)["code"]
    for _ in range(3):
        client.get("/" + code)
    stats = client.get(f"/api/v1/urls/{code}")
    assert stats.status_code == 200
    body = stats.json()
    assert (body["target_url"], body["hits"]) == (TARGET, 3)
    assert "created_at" in body


@pytest.mark.parametrize("path", ["/zzzzzzz", "/api/v1/urls/zzzzzzz"])
def test_unknown_code_returns_404(client, path):
    assert client.get(path).status_code == 404


@pytest.mark.parametrize("path", ["/bad", "/bad-cod", "/api/v1/urls/bad"])
def test_malformed_code_returns_404_without_a_database(offline_client, path):
    assert offline_client().get(path).status_code == 404


@pytest.mark.parametrize("body", [{}, {"url": ""}, {"url": "ftp://example.com"}, {"url": 5}])
def test_invalid_body_returns_422(offline_client, body):
    assert offline_client().post("/api/v1/urls", json=body).status_code == 422


def test_code_collision_is_retried(client, monkeypatch):
    taken = create(client)["code"]
    from urlshort.codes import generate_code

    fresh = generate_code()
    codes = iter([taken, fresh])
    monkeypatch.setattr("urlshort.main.generate_code", lambda: next(codes))
    assert create(client)["code"] == fresh


def test_create_gives_up_after_five_collisions(client, monkeypatch):
    taken = create(client)["code"]
    calls = []
    monkeypatch.setattr("urlshort.main.generate_code", lambda: calls.append(1) or taken)
    assert client.post("/api/v1/urls", json={"url": TARGET}).status_code == 500
    assert len(calls) == 5


def test_readyz_with_database(client):
    assert client.get("/readyz").status_code == 200


def test_database_down_only_affects_routes_that_need_it(offline_client):
    client = offline_client()
    assert client.get("/healthz").status_code == 200
    assert client.get("/readyz").status_code == 503
    assert client.get("/abcdefg").status_code == 500


def test_startup_fails_if_database_stays_unreachable(make_app, monkeypatch):
    monkeypatch.setattr("urlshort.db.STARTUP_TIMEOUT_S", 1)
    app = make_app(DATABASE_URL="postgresql://u:p@127.0.0.1:1/x")
    with pytest.raises(psycopg.OperationalError):
        with TestClient(app):
            pass


@pytest.mark.parametrize(
    "env",
    [{"CHAOS_ERROR_RATE": "1.5"}, {"CHAOS_ERROR_RATE": "-0.1"}, {"CHAOS_LATENCY_MS": "-1"}],
)
def test_invalid_chaos_settings_are_rejected(make_app, env):
    with pytest.raises(ValueError):
        make_app(**env)


def test_database_can_be_configured_from_separate_variables(monkeypatch):
    from urlshort.config import Settings

    monkeypatch.delenv("DATABASE_URL", raising=False)
    for name, value in {"HOST": "db", "PORT": "5433", "NAME": "n", "USER": "u"}.items():
        monkeypatch.setenv("DB_" + name, value)
    monkeypatch.setenv("DB_PASSWORD", "p w'x")
    parsed = psycopg.conninfo.conninfo_to_dict(Settings.from_env().database_url)
    assert parsed == {
        "host": "db", "port": "5433", "dbname": "n", "user": "u", "password": "p w'x",
    }  # fmt: skip
