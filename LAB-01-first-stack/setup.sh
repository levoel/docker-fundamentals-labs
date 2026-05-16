#!/usr/bin/env bash
set -euo pipefail

echo "[setup] LAB-01 bootstrap..."

# Проверка docker
if ! docker version > /dev/null 2>&1; then
  echo "[FAIL] Docker daemon недоступен. Запусти OrbStack/Rancher/Docker Desktop."
  exit 1
fi

DOCKER_SERVER_VERSION=$(docker version --format '{{.Server.Version}}' 2>/dev/null || echo "unknown")
echo "[setup] Docker Engine: ${DOCKER_SERVER_VERSION}"

# Pre-pull images (идемпотентно: если уже есть, docker pull просто проверяет диджест)
echo "[setup] Pre-pull hello-world..."
docker pull hello-world:latest > /dev/null

echo "[setup] Pre-pull postgres:16..."
docker pull postgres:16 > /dev/null

echo "[setup] Pre-pull adminer:latest..."
docker pull adminer:latest > /dev/null

# Чистим следы прошлого прогона лабы, если есть (идемпотентно)
for c in pg adminer; do
  if docker ps -a --format '{{.Names}}' | grep -qx "$c"; then
    echo "[setup] Удаляю старый контейнер: $c"
    docker rm -f "$c" > /dev/null
  fi
done

if docker network ls --format '{{.Name}}' | grep -qx "lab01-net"; then
  echo "[setup] Удаляю старую сеть lab01-net"
  docker network rm lab01-net > /dev/null || true
fi

if docker volume ls --format '{{.Name}}' | grep -qx "pgdata"; then
  echo "[setup] ВНИМАНИЕ: оставляю существующий volume pgdata (данные могут быть нужны)"
fi

echo "[setup] Done. Можно открывать README.md и начинать с Шага 1."
