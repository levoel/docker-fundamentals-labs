#!/usr/bin/env bash
set -euo pipefail

echo "[setup] LAB-02 bootstrap..."

docker version > /dev/null 2>&1 || { echo "[FAIL] Docker не запущен"; exit 1; }

# BuildKit включён по умолчанию в Docker 23+, но на всякий случай экспортируем
export DOCKER_BUILDKIT=1

# Pre-pull базовых образов чтобы первый build был быстрее
echo "[setup] Pre-pull python:3.13-slim..."
docker pull python:3.13-slim > /dev/null

# Опционально подтянем толстый образ если планируется Шаг 1
if [ "${PULL_FAT:-0}" = "1" ]; then
  echo "[setup] Pre-pull python:3.13 (1 ГБ, можно пропустить через PULL_FAT=0)..."
  docker pull python:3.13 > /dev/null
fi

# Чистим следы прошлых прогонов лабы (контейнеры/образы с теми тегами)
for c in etl1 etl4 etl5 etl-final; do
  if docker ps -a --format '{{.Names}}' | grep -qx "$c"; then
    docker rm -f "$c" > /dev/null
  fi
done

echo "[setup] Done. Перейди в templates/ и открывай README.md."
echo "[setup] Подсказка: финальный Dockerfile лежит в expected/Dockerfile — подсматривай если застрял."
