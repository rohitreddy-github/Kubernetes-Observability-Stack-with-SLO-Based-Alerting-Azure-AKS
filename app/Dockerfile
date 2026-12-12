# --- builder: install dependencies into a virtualenv ---
FROM python:3.12.16-slim AS builder
WORKDIR /app
COPY requirements.txt .
RUN python -m venv /app/venv \
    && /app/venv/bin/pip install --no-cache-dir -r requirements.txt

# --- final image: virtualenv + source, non-root ---
FROM python:3.12.16-slim
ENV PATH=/app/venv/bin:$PATH \
    PYTHONPATH=/app/src \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1
RUN useradd --uid 10001 --no-create-home --shell /usr/sbin/nologin app
WORKDIR /app
COPY --from=builder /app/venv /app/venv
COPY src /app/src
USER 10001
EXPOSE 8000
CMD ["uvicorn", "urlshort.main:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "1"]
