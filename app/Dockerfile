# syntax=docker/dockerfile:1

# ---- Stage 1: cài dependency vào /install ----
FROM python:3.12-slim AS builder
WORKDIR /build
COPY requirements.txt .
RUN pip install --no-cache-dir --prefix=/install -r requirements.txt

# ---- Stage 2: test (CI chạy: docker build --target test .) ----
FROM python:3.12-slim AS test
WORKDIR /app
COPY requirements.txt requirements-dev.txt ./
RUN pip install --no-cache-dir -r requirements-dev.txt
COPY pyproject.toml ./
COPY src/ ./src
COPY tests/ ./tests
RUN ruff check src tests && ruff format --check src tests && pytest -q

# ---- Stage 3: runtime (image chạy thật, không chứa pytest/ruff) ----
FROM python:3.12-slim AS runtime
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PYTHONPATH=/app/src
RUN useradd --create-home --uid 10001 app
WORKDIR /app
COPY --from=builder /install /usr/local
COPY src/ ./src

# git SHA được truyền vào lúc build: docker build --build-arg APP_VERSION=$(git rev-parse --short HEAD)
ARG APP_VERSION=dev
ENV APP_VERSION=${APP_VERSION}

USER app
EXPOSE 8000
HEALTHCHECK --interval=30s --timeout=3s --start-period=15s --retries=3 \
    CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=2)" || exit 1

# --no-access-log: đã có access log dạng JSON trong middleware
CMD ["uvicorn", "shipfast.main:app", "--host", "0.0.0.0", "--port", "8000", "--no-access-log"]
