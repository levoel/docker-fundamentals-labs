# LAB-02 — Production-ready Dockerfile для Python ETL
#
# Целевые характеристики финального образа:
#   - размер < 250 МБ
#   - запуск под non-root (UID 1000)
#   - HEALTHCHECK на /healthz
#   - все зависимости из wheel'ов (нет gcc в runtime)
#   - BuildKit cache mount для pip (ускоряет rebuild)
#
# Сборка: docker build -t etl:final .
# Запуск: docker run -d -p 8000:8000 --name etl etl:final

# syntax=docker/dockerfile:1.7
# ^^ опционально, но даёт стабильное поведение --mount=type=cache

# ============================================================================
# Stage 1: builder — компилируем wheel'ы зависимостей
# ============================================================================
FROM python:3.13-slim AS builder

# Минимум для сборки C-расширений (на случай если для какого-то пакета не будет wheel)
RUN apt-get update \
    && apt-get install -y --no-install-recommends gcc \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /build
COPY app/requirements.txt .

# pip cache mount: BuildKit кэширует /root/.cache/pip между сборками,
# второй build с тем же requirements.txt — за секунды.
RUN --mount=type=cache,target=/root/.cache/pip \
    pip wheel --wheel-dir /wheels -r requirements.txt

# ============================================================================
# Stage 2: runtime — минимальный slim, ставим из готовых wheels
# ============================================================================
FROM python:3.13-slim AS runtime

# Не пишем .pyc, не буферизуем stdout (Kubernetes logs/Airflow видят сразу)
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app

# Копируем wheels из builder, ставим без сети (--no-index) и сразу чистим
COPY --from=builder /wheels /wheels
COPY app/requirements.txt .
RUN pip install --no-index --find-links=/wheels -r requirements.txt \
    && rm -rf /wheels requirements.txt

# Non-root user: системный, без shell, без home директории
RUN groupadd --system --gid 1000 app \
    && useradd --system --uid 1000 --gid app --no-create-home --shell /usr/sbin/nologin app

# Копируем исходники с правильным владельцем
COPY --chown=app:app app/ .

USER app

EXPOSE 8000

# HEALTHCHECK через python (curl в slim нет, ставить ради этого — лишние 5 МБ)
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
    CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://localhost:8000/healthz').status==200 else 1)"

# JSON-форма CMD — uvicorn получит SIGTERM корректно при docker stop
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]
