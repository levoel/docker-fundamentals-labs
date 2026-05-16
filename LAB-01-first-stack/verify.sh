#!/usr/bin/env bash
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
fail() { echo -e "${RED}[FAIL]${NC} $1"; exit 1; }
ok()   { echo -e "${GREEN}[OK]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }

echo "=== LAB-01 verify ==="

# 1. Docker engine version >= 25 (мы рекомендуем 28, но 25+ хватает для всех команд)
docker version > /dev/null 2>&1 || fail "Docker daemon недоступен"
SERVER_VER=$(docker version --format '{{.Server.Version}}' 2>/dev/null)
MAJOR=$(echo "$SERVER_VER" | cut -d. -f1)
if [ "$MAJOR" -lt 25 ]; then
  fail "Docker Engine $SERVER_VER слишком старый, нужен >= 25"
fi
ok "Docker Engine $SERVER_VER"

# 2. hello-world image должен был быть выполнен (есть в локальном кэше)
if docker images --format '{{.Repository}}' | grep -qx "hello-world"; then
  ok "hello-world image присутствует локально"
else
  warn "hello-world не запускался — выполни 'docker run hello-world'"
fi

# 3. Postgres контейнер должен быть запущен и healthy (или хотя бы up)
if docker ps --format '{{.Names}}' | grep -qx "pg"; then
  # Проверка готовности через pg_isready
  if docker exec pg pg_isready -U postgres > /dev/null 2>&1; then
    ok "Postgres контейнер 'pg' запущен и принимает соединения"
  else
    fail "Контейнер 'pg' запущен, но Postgres не отвечает на pg_isready"
  fi
else
  fail "Контейнер с именем 'pg' не запущен. Подними его командой из Шага 2 или Шага 6."
fi

# 4. Adminer на 8080
if docker ps --format '{{.Names}}' | grep -qx "adminer"; then
  ok "Adminer контейнер запущен"
  # Проверка HTTP
  if command -v curl > /dev/null 2>&1; then
    HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" http://localhost:8080 || echo "000")
    if [ "$HTTP_CODE" = "200" ] || [ "$HTTP_CODE" = "302" ]; then
      ok "Adminer отвечает на http://localhost:8080 (HTTP $HTTP_CODE)"
    else
      fail "Adminer не отвечает на http://localhost:8080 (HTTP $HTTP_CODE)"
    fi
  else
    warn "curl не установлен — пропускаю HTTP-проверку Adminer"
  fi
else
  warn "Контейнер 'adminer' не запущен (если ты на Шаге 5-6, это нормально)"
fi

# 5. User-defined network существует
if docker network ls --format '{{.Name}}' | grep -qx "lab01-net"; then
  ok "Сеть 'lab01-net' создана"
else
  warn "Сети 'lab01-net' нет — создай через 'docker network create lab01-net'"
fi

# 6. Named volume pgdata (опционально, нужен на Шаге 6+)
if docker volume ls --format '{{.Name}}' | grep -qx "pgdata"; then
  ok "Named volume 'pgdata' существует"
else
  warn "Volume 'pgdata' не создан (нужен только начиная с Шага 6)"
fi

echo ""
ok "All required checks passed"
