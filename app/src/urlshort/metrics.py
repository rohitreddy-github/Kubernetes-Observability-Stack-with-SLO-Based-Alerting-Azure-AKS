"""Prometheus metrics and the middleware that records them.

Written by hand with prometheus_client instead of an auto-instrumentation library.
"""

import logging
import time
import uuid
from contextlib import contextmanager

from prometheus_client import Counter, Gauge, Histogram
from starlette.datastructures import Headers
from starlette.routing import Match

log = logging.getLogger("urlshort.access")

# --- RED metrics (rate, errors, duration) ---
HTTP_REQUESTS = Counter("http_requests_total", "HTTP requests", ["method", "route", "status"])
HTTP_DURATION = Histogram(
    "http_request_duration_seconds",
    "HTTP request duration",
    ["method", "route"],
    # 0.3 is the latency SLO threshold, so it must be an exact bucket boundary.
    buckets=[0.005, 0.01, 0.025, 0.05, 0.1, 0.2, 0.3, 0.5, 1, 2.5, 5],
)
HTTP_IN_PROGRESS = Gauge("http_requests_in_progress", "Requests in progress", ["method", "route"])

# --- Database metrics ---
DB_DURATION = Histogram(
    "db_query_duration_seconds",
    "Database query duration, including the wait for a pooled connection",
    ["query"],
    buckets=[0.001, 0.0025, 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1],
)
DB_ERRORS = Counter("db_errors_total", "Failed database queries", ["query"])

# --- Business metrics ---
URLS_CREATED = Counter("urls_created_total", "Short URLs created")
REDIRECTS = Counter("redirects_total", "Redirect lookups", ["result"])

CHAOS_ACTIVE = Gauge("chaos_active", "1 if this fault injection is configured", ["type"])

# Probes and scrapes are not user traffic. Counting them would dilute the SLIs.
EXCLUDED_ROUTES = {"/metrics", "/healthz", "/readyz"}
UNMATCHED = "unmatched"
KNOWN_METHODS = {"GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"}


def route_template(scope) -> str:
    """Return e.g. "/{code}" instead of the raw path, so label values stay bounded."""
    for route in scope["app"].router.routes:
        match, _ = route.matches(scope)
        if match is Match.FULL:
            return route.path
    return UNMATCHED


@contextmanager
def observe_query(query: str):
    """Time a database query and count it as an error if it raises."""
    start = time.perf_counter()
    try:
        yield
    except Exception:
        DB_ERRORS.labels(query).inc()
        raise
    finally:
        DB_DURATION.labels(query).observe(time.perf_counter() - start)


class MetricsMiddleware:
    """Outermost middleware: records metrics and one access-log line per request."""

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.app(scope, receive, send)
        route = route_template(scope)
        if route in EXCLUDED_ROUTES:
            return await self.app(scope, receive, send)

        # Clients can send any string as a method, so unknown ones share one label.
        method = scope["method"] if scope["method"] in KNOWN_METHODS else "OTHER"
        status = 500  # stays 500 if the app raises before it starts a response

        async def send_and_record_status(message):
            nonlocal status
            if message["type"] == "http.response.start":
                status = message["status"]
            await send(message)

        start = time.perf_counter()
        with HTTP_IN_PROGRESS.labels(method, route).track_inprogress():
            try:
                await self.app(scope, receive, send_and_record_status)
            finally:
                duration = time.perf_counter() - start
                HTTP_REQUESTS.labels(method, route, str(status)).inc()
                HTTP_DURATION.labels(method, route).observe(duration)
                request_id = Headers(scope=scope).get("x-request-id", "")[:128]
                log.info(
                    "request",
                    extra={
                        "fields": {
                            "method": method,
                            "route": route,
                            "status": status,
                            "duration_ms": round(duration * 1000, 2),
                            "request_id": request_id or str(uuid.uuid4()),
                        }
                    },
                )
