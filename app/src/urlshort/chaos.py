"""Fault injection, controlled only by env vars (there is no HTTP endpoint for it)."""

import asyncio
import logging
import random

from starlette.responses import JSONResponse

from .metrics import CHAOS_ACTIVE, EXCLUDED_ROUTES, UNMATCHED, route_template

log = logging.getLogger("urlshort.chaos")


class ChaosMiddleware:
    """Runs inside MetricsMiddleware, so injected faults are measured like real ones."""

    def __init__(self, app, latency_ms: int, error_rate: float):
        self.app = app
        self.latency_ms = latency_ms
        self.error_rate = error_rate

    async def __call__(self, scope, receive, send):
        active = self.latency_ms > 0 or self.error_rate > 0
        if not active or scope["type"] != "http":
            return await self.app(scope, receive, send)
        route = route_template(scope)
        if route in EXCLUDED_ROUTES or route == UNMATCHED:
            return await self.app(scope, receive, send)

        if self.latency_ms > 0:
            await asyncio.sleep(self.latency_ms / 1000)
        if random.random() < self.error_rate:
            response = JSONResponse({"error": "injected"}, status_code=500)
            return await response(scope, receive, send)
        await self.app(scope, receive, send)


def announce(latency_ms: int, error_rate: float) -> None:
    """Expose the chaos configuration as a metric and warn if it is active."""
    CHAOS_ACTIVE.labels("latency").set(latency_ms > 0)
    CHAOS_ACTIVE.labels("error").set(error_rate > 0)
    if latency_ms > 0 or error_rate > 0:
        log.warning("CHAOS ACTIVE: latency_ms=%s error_rate=%s", latency_ms, error_rate)
