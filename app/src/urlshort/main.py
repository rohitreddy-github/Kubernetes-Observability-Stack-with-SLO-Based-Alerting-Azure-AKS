"""FastAPI application and routes.

Run with ONE uvicorn worker per container and scale with replicas instead.
Several workers would each keep their own metrics in memory, so every scrape would
hit a random worker. Fixing that needs prometheus_client's multiprocess mode, which
is complicated and unnecessary when Kubernetes can simply run more pods.

Handlers that use the database are plain `def`, so FastAPI runs them in a thread pool
and the blocking driver never stalls the event loop.
"""

import json
import logging
import sys
from contextlib import asynccontextmanager
from datetime import datetime

import psycopg
from fastapi import FastAPI, HTTPException, Request, Response
from fastapi.responses import JSONResponse, RedirectResponse
from prometheus_client import CONTENT_TYPE_LATEST, generate_latest
from pydantic import BaseModel, field_validator

from . import chaos
from .codes import generate_code, is_valid_code, validate_url
from .config import Settings
from .db import Database
from .metrics import REDIRECTS, URLS_CREATED, MetricsMiddleware

log = logging.getLogger("urlshort")

MAX_CODE_ATTEMPTS = 5


class JsonFormatter(logging.Formatter):
    def format(self, record: logging.LogRecord) -> str:
        entry = {
            "time": self.formatTime(record),
            "level": record.levelname,
            "logger": record.name,
            "message": record.getMessage(),
            **getattr(record, "fields", {}),
        }
        if record.exc_info:
            entry["exception"] = self.formatException(record.exc_info)
        return json.dumps(entry)


def configure_logging(level: str) -> None:
    handler = logging.StreamHandler(sys.stdout)
    handler.setFormatter(JsonFormatter())
    logging.basicConfig(level=level, handlers=[handler], force=True)
    # Send uvicorn's own messages through our JSON handler, and drop its access log:
    # MetricsMiddleware already writes one line per request.
    for name in ("uvicorn", "uvicorn.error"):
        logging.getLogger(name).handlers.clear()
        logging.getLogger(name).propagate = True
    logging.getLogger("uvicorn.access").disabled = True


class CreateUrl(BaseModel):
    url: str

    _validate_url = field_validator("url")(validate_url)


class CreatedUrl(BaseModel):
    code: str
    short_url: str
    target_url: str


class UrlStats(BaseModel):
    target_url: str
    hits: int
    created_at: datetime


def create_app() -> FastAPI:
    settings = Settings.from_env()
    configure_logging(settings.log_level)
    chaos.announce(settings.chaos_latency_ms, settings.chaos_error_rate)
    db = Database(settings.database_url, settings.db_pool_max)

    @asynccontextmanager
    async def lifespan(_: FastAPI):
        db.start()  # raises after ~30 s without a database; uvicorn then exits non-zero
        yield
        db.close()

    # The interactive docs are off, so every route here is a real API or ops route.
    app = FastAPI(title="urlshort", lifespan=lifespan, openapi_url=None)
    # The middleware added last runs first, so metrics also see the injected faults.
    app.add_middleware(
        chaos.ChaosMiddleware,
        latency_ms=settings.chaos_latency_ms,
        error_rate=settings.chaos_error_rate,
    )
    app.add_middleware(MetricsMiddleware)

    @app.exception_handler(psycopg.Error)
    def database_error(_: Request, exc: psycopg.Error):
        log.error("database error: %s: %s", type(exc).__name__, exc)
        return JSONResponse({"error": "database error"}, status_code=500)

    # Operational routes come first: "/healthz" also has the shape of a short code.
    # They are async, so a full thread pool cannot make the liveness probe fail.
    @app.get("/healthz")
    async def healthz():
        return {"status": "ok"}

    @app.get("/metrics")
    async def metrics():
        return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)

    @app.get("/readyz")
    def readyz():
        try:
            db.ping()
        except psycopg.Error:
            return JSONResponse({"status": "database unavailable"}, status_code=503)
        return {"status": "ready"}

    @app.post("/api/v1/urls", status_code=201)
    def create_url(body: CreateUrl) -> CreatedUrl:
        for _ in range(MAX_CODE_ATTEMPTS):
            code = generate_code()
            if db.insert_url(code, body.url):
                URLS_CREATED.inc()
                return CreatedUrl(
                    code=code, short_url=f"{settings.base_url}/{code}", target_url=body.url
                )
        raise HTTPException(500, "could not generate a unique code")

    @app.get("/api/v1/urls/{code}")
    def url_stats(code: str) -> UrlStats:
        stats = db.get_stats(code) if is_valid_code(code) else None
        if stats is None:
            raise HTTPException(404, "unknown code")
        return UrlStats(**stats)

    @app.get("/{code}")
    def redirect(code: str):
        target_url = db.resolve_code(code) if is_valid_code(code) else None
        if target_url is None:
            REDIRECTS.labels("miss").inc()
            raise HTTPException(404, "unknown code")
        REDIRECTS.labels("hit").inc()
        return RedirectResponse(target_url, status_code=302)

    return app


app = create_app()
