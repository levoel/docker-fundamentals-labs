#!/usr/bin/env bash
set -euo pipefail

echo "[setup] LAB-03 bootstrap..."

docker version > /dev/null 2>&1 || { echo "[FAIL] Docker не запущен"; exit 1; }
docker compose version > /dev/null 2>&1 || { echo "[FAIL] docker compose недоступен (нужна Compose v2)"; exit 1; }

COMPOSE_VER=$(docker compose version --short 2>/dev/null || echo "unknown")
echo "[setup] Docker Compose: ${COMPOSE_VER}"

# Pre-pull тяжёлых образов
echo "[setup] Pre-pull postgres:16-alpine..."
docker pull postgres:16-alpine > /dev/null

echo "[setup] Pre-pull apache/airflow:2.10.3-python3.12 (это ~1 ГБ, может занять минуту)..."
docker pull apache/airflow:2.10.3-python3.12 > /dev/null

# AIRFLOW_UID — для Linux хостов, чтобы logs волюм был writable
if [ "$(uname -s)" = "Linux" ]; then
  HOST_UID=$(id -u)
  if [ -f templates/.env ]; then
    if ! grep -q "AIRFLOW_UID" templates/.env; then
      echo "AIRFLOW_UID=${HOST_UID}" >> templates/.env
      echo "[setup] AIRFLOW_UID=${HOST_UID} добавлен в templates/.env"
    fi
  else
    echo "AIRFLOW_UID=${HOST_UID}" > templates/.env
    echo "[setup] Создан templates/.env с AIRFLOW_UID=${HOST_UID}"
  fi
fi

# Чистим следы прошлого прогона (только контейнеры, volumes оставляем — могут быть нужны студенту)
for c in lab03-postgres lab03-airflow-init lab03-airflow-webserver lab03-airflow-scheduler; do
  if docker ps -a --format '{{.Names}}' | grep -qx "$c"; then
    echo "[setup] Удаляю старый контейнер: $c"
    docker rm -f "$c" > /dev/null
  fi
done

echo "[setup] Done. Перейди в templates/ и работай по README.md."
echo "[setup] Первый 'docker compose up -d' может занять 5-7 минут (миграции БД)."
