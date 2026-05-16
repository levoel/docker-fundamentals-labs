# LAB-02 — Dockerfile starter
#
# TODO для студента:
#   Шаг 1: написать минимальный single-stage Dockerfile (FROM python:3.13)
#   Шаг 2: заменить базовый образ на python:3.13-slim
#   Шаг 3: перевести на multi-stage (builder + runtime)
#   Шаг 4: добавить non-root user (UID 1000)
#   Шаг 5: добавить HEALTHCHECK
#   Шаг 6: создать .dockerignore (отдельный файл рядом)
#   Шаг 7: BuildKit cache mount для pip (опционально)
#
# Финальная цель: образ < 250 МБ, USER не root, healthcheck работает.
# См. README.md и expected/Dockerfile.

FROM python:3.13

# TODO Шаг 1: реализуй минимальную сборку:
#   - WORKDIR /app
#   - COPY app/requirements.txt + RUN pip install
#   - COPY app/
#   - EXPOSE 8000
#   - CMD uvicorn main:app --host 0.0.0.0 --port 8000
