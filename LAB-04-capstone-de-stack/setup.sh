#!/usr/bin/env bash
set -euo pipefail

echo "[setup] LAB-04 bootstrap..."

docker version > /dev/null 2>&1 || { echo "[FAIL] Docker не запущен"; exit 1; }
docker compose version > /dev/null 2>&1 || { echo "[FAIL] Compose v2 недоступен"; exit 1; }

# Проверим что хватит памяти (warning, не fail)
if command -v docker > /dev/null; then
  TOTAL_MEM_MB=$(docker info --format '{{.MemTotal}}' 2>/dev/null | awk '{print int($1/1024/1024)}' || echo "0")
  if [ "${TOTAL_MEM_MB}" -gt 0 ] && [ "${TOTAL_MEM_MB}" -lt 4096 ]; then
    echo "[setup] ВНИМАНИЕ: Docker engine видит только ${TOTAL_MEM_MB} МБ RAM. Стенд требует минимум 4 ГБ, рекомендуется 6 ГБ."
    echo "[setup] Увеличь в настройках OrbStack/Rancher Desktop."
  fi
fi

# Pre-pull (параллельно для скорости)
echo "[setup] Pre-pull base images (это может занять минуту-две)..."
{
  docker pull python:3.13-slim > /dev/null &
  docker pull postgres:16-alpine > /dev/null &
  docker pull bitnami/kafka:3.8 > /dev/null &
  docker pull provectuslabs/kafka-ui:v0.7.2 > /dev/null &
  wait
}
echo "[setup] Base images ready."

# Чистим следы прошлого прогона
for c in lab04-postgres lab04-kafka lab04-producer lab04-consumer lab04-kafka-ui; do
  if docker ps -a --format '{{.Names}}' | grep -qx "$c"; then
    echo "[setup] Удаляю старый контейнер: $c"
    docker rm -f "$c" > /dev/null
  fi
done

echo "[setup] Done. cd templates/ && docker compose up --build --wait"
