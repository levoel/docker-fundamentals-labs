#!/usr/bin/env bash
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
fail() { echo -e "${RED}[FAIL]${NC} $1"; exit 1; }
ok()   { echo -e "${GREEN}[OK]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }

IMAGE="${IMAGE:-etl:final}"
CONTAINER_NAME="lab02-verify-$$"

echo "=== LAB-02 verify (image=${IMAGE}) ==="

# 0. Образ существует
if ! docker image inspect "$IMAGE" > /dev/null 2>&1; then
  fail "Образ '$IMAGE' не найден. Собери его: docker build -t $IMAGE ."
fi
ok "Образ '$IMAGE' существует"

# 1. Размер < 250 МБ
SIZE_BYTES=$(docker image inspect "$IMAGE" --format '{{.Size}}')
SIZE_MB=$(( SIZE_BYTES / 1024 / 1024 ))
if [ "$SIZE_MB" -gt 250 ]; then
  fail "Размер образа ${SIZE_MB} МБ > 250 МБ. Проверь что используешь slim + multi-stage."
fi
ok "Размер образа: ${SIZE_MB} МБ (< 250 МБ)"

# 2. .dockerignore присутствует в build-контексте (рядом с Dockerfile)
DOCKERFILE_DIR="."
if [ -f "templates/Dockerfile" ]; then DOCKERFILE_DIR="templates"; fi

if [ -f "$DOCKERFILE_DIR/.dockerignore" ]; then
  ok ".dockerignore присутствует в $DOCKERFILE_DIR/"
else
  warn ".dockerignore не найден в $DOCKERFILE_DIR/. Создай его (см. Шаг 6)."
fi

# 3. USER не root
CONFIGURED_USER=$(docker image inspect "$IMAGE" --format '{{.Config.User}}' 2>/dev/null || echo "")
if [ -z "$CONFIGURED_USER" ] || [ "$CONFIGURED_USER" = "0" ] || [ "$CONFIGURED_USER" = "root" ]; then
  fail "Образ запускается под root (User='$CONFIGURED_USER'). Добавь 'USER app' в Dockerfile."
fi
ok "USER не root: '$CONFIGURED_USER'"

# 4. HEALTHCHECK определён
HEALTHCHECK_RAW=$(docker image inspect "$IMAGE" --format '{{json .Config.Healthcheck}}')
if [ "$HEALTHCHECK_RAW" = "null" ] || [ -z "$HEALTHCHECK_RAW" ]; then
  fail "HEALTHCHECK не определён в Dockerfile."
fi
ok "HEALTHCHECK определён"

# 5. Контейнер запускается и /healthz возвращает 200
echo "[verify] Запускаю контейнер для runtime-проверок..."
docker run -d --rm --name "$CONTAINER_NAME" -p 8000:8000 "$IMAGE" > /dev/null
cleanup() { docker rm -f "$CONTAINER_NAME" > /dev/null 2>&1 || true; }
trap cleanup EXIT

# Ждём healthcheck (start-period обычно 5s)
for i in {1..20}; do
  STATUS=$(docker inspect --format='{{.State.Health.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo "unknown")
  if [ "$STATUS" = "healthy" ]; then
    break
  fi
  sleep 1
done

FINAL_STATUS=$(docker inspect --format='{{.State.Health.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo "unknown")
if [ "$FINAL_STATUS" != "healthy" ]; then
  fail "Контейнер не стал healthy за 20 сек (status=$FINAL_STATUS). Проверь HEALTHCHECK и /healthz."
fi
ok "Контейнер стал healthy"

# 6. HTTP curl /healthz
if command -v curl > /dev/null 2>&1; then
  HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" http://localhost:8000/healthz || echo "000")
  if [ "$HTTP_CODE" != "200" ]; then
    fail "GET /healthz вернул HTTP $HTTP_CODE (ожидалось 200)"
  fi
  ok "GET /healthz -> 200"

  # 7. /process работает
  RESPONSE=$(curl -s -X POST http://localhost:8000/process \
    -H "Content-Type: application/json" \
    -d '{"csv":"a,b\n1,2\n3,4"}' || echo "")
  if echo "$RESPONSE" | grep -q '"rows":2'; then
    ok "POST /process работает корректно: $RESPONSE"
  else
    fail "POST /process вернул неожиданный ответ: $RESPONSE"
  fi
else
  warn "curl не установлен — runtime HTTP-проверки пропущены"
fi

# 8. id внутри контейнера != root
ID_OUTPUT=$(docker exec "$CONTAINER_NAME" id 2>/dev/null || echo "")
if echo "$ID_OUTPUT" | grep -q "uid=0"; then
  fail "Внутри контейнера uid=0 (root). USER не применился."
fi
ok "Внутри контейнера: $ID_OUTPUT"

echo ""
ok "All checks passed. Production-ready образ готов."
