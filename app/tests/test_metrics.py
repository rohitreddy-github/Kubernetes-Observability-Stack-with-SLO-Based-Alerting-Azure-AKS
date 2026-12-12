import json
import time

import pytest
from prometheus_client.parser import text_string_to_metric_families


def metric(client, name, **labels):
    """Value of one sample, read from /metrics like Prometheus does (0 if absent)."""
    text = client.get("/metrics").text
    for family in text_string_to_metric_families(text):
        for sample in family.samples:
            if sample.name == name and sample.labels == labels:
                return sample.value
    return 0


def total_requests(client):
    text = client.get("/metrics").text
    return sum(
        s.value
        for f in text_string_to_metric_families(text)
        for s in f.samples
        if s.name == "http_requests_total"
    )


def test_redirects_are_counted_by_route_template(client):
    code = client.post("/api/v1/urls", json={"url": "https://example.com"}).json()["code"]
    labels = {"method": "GET", "route": "/{code}", "status": "302"}
    before = metric(client, "http_requests_total", **labels)
    client.get("/" + code)
    assert metric(client, "http_requests_total", **labels) == before + 1

    text = client.get("/metrics").text
    assert 'http_requests_total{method="GET",route="/{code}",status="302"}' in text
    assert 'le="0.3"' in text
    assert code not in text


def test_business_and_db_metrics(client):
    names = {
        "created": ("urls_created_total", {}),
        "hit": ("redirects_total", {"result": "hit"}),
        "miss": ("redirects_total", {"result": "miss"}),
        "insert": ("db_query_duration_seconds_count", {"query": "insert_url"}),
        "resolve": ("db_query_duration_seconds_count", {"query": "resolve_code"}),
        "stats": ("db_query_duration_seconds_count", {"query": "get_stats"}),
        "ready": ("db_query_duration_seconds_count", {"query": "readiness"}),
    }

    def read():
        return {k: metric(client, name, **labels) for k, (name, labels) in names.items()}

    before = read()
    code = client.post("/api/v1/urls", json={"url": "https://example.com"}).json()["code"]
    client.get("/" + code)
    client.get("/zzzzzzz")
    client.get(f"/api/v1/urls/{code}")
    client.get("/readyz")
    after = read()
    assert {k: after[k] - before[k] for k in names} == {
        "created": 1, "hit": 1, "miss": 1, "insert": 1, "resolve": 2, "stats": 1, "ready": 1,
    }  # fmt: skip


def test_health_and_metrics_routes_are_not_counted(client):
    before = total_requests(client)
    for path in ("/healthz", "/readyz", "/metrics"):
        assert client.get(path).status_code == 200
    assert total_requests(client) == before


def test_unmatched_requests_share_one_bounded_label(offline_client):
    client = offline_client()
    labels = {"route": "unmatched", "status": "404"}
    get_before = metric(client, "http_requests_total", method="GET", **labels)
    other_before = metric(client, "http_requests_total", method="OTHER", **labels)
    client.get("/no/such/path")
    client.get("/another/wrong/path")
    client.request("MADEUP", "/no/such/path")
    assert metric(client, "http_requests_total", method="GET", **labels) == get_before + 2
    assert metric(client, "http_requests_total", method="OTHER", **labels) == other_before + 1


def test_database_failures_are_counted(offline_client):
    client = offline_client()
    labels = {"method": "GET", "route": "/{code}", "status": "500"}
    http_before = metric(client, "http_requests_total", **labels)
    db_before = metric(client, "db_errors_total", query="resolve_code")
    client.get("/abcdefg")
    assert metric(client, "http_requests_total", **labels) == http_before + 1
    assert metric(client, "db_errors_total", query="resolve_code") == db_before + 1


def test_injected_errors_return_500_and_are_counted(offline_client):
    client = offline_client(CHAOS_ERROR_RATE="1.0")
    labels = {"method": "GET", "route": "/{code}", "status": "500"}
    before = metric(client, "http_requests_total", **labels)
    response = client.get("/abcdefg")
    assert (response.status_code, response.json()) == (500, {"error": "injected"})
    assert metric(client, "http_requests_total", **labels) == before + 1
    assert client.get("/healthz").status_code == 200
    assert metric(client, "chaos_active", type="error") == 1
    assert metric(client, "chaos_active", type="latency") == 0


def test_injected_latency_shows_up_in_the_histogram(offline_client):
    client = offline_client(CHAOS_LATENCY_MS="350")
    labels = {"method": "GET", "route": "/{code}"}
    count_before = metric(client, "http_request_duration_seconds_count", **labels)
    fast_before = metric(client, "http_request_duration_seconds_bucket", le="0.3", **labels)
    client.get("/bad")
    assert metric(client, "http_request_duration_seconds_count", **labels) == count_before + 1
    assert metric(client, "http_request_duration_seconds_bucket", le="0.3", **labels) == fast_before
    start = time.perf_counter()
    client.get("/healthz")
    assert time.perf_counter() - start < 0.3
    assert metric(client, "chaos_active", type="latency") == 1


def test_in_progress_gauge_returns_to_zero(offline_client):
    client = offline_client()
    client.get("/bad")
    assert metric(client, "http_requests_in_progress", method="GET", route="/{code}") == 0


@pytest.mark.parametrize("sent, expected", [("req-42", "req-42"), (None, None)])
def test_access_log_is_json_with_route_template(offline_client, capsys, sent, expected):
    client = offline_client()
    client.get("/bad", headers={"X-Request-ID": sent} if sent else {})
    lines = [json.loads(line) for line in capsys.readouterr().out.splitlines()]
    entry = next(line for line in lines if line.get("route") == "/{code}")
    assert (entry["method"], entry["status"]) == ("GET", 404)
    assert entry["duration_ms"] >= 0
    if expected:
        assert entry["request_id"] == expected
    else:
        assert len(entry["request_id"]) == 36
