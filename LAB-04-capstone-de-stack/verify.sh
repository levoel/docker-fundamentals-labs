#!/usr/bin/env bash
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
fail() { echo -e "${RED}[FAIL]${NC} $1"; exit 1; }
ok()   { echo -e "${GREEN}[OK]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }

COMPOSE_DIR="templates"
if [ -f "compose.yml" ] && [ ! -f "templates/compose.yml" ]; then
  COMPOSE_DIR="."
fi

if [ ! -f "$COMPOSE_DIR/compose.yml" ]; then
  fail "compose.yml не найден"
fi

echo "=== LAB-04 verify (compose dir: $COMPOSE_DIR) ==="

# 1. compose валиден
if ! ( cd "$COMPOSE_DIR" && docker compose config --quiet ) ; then
  fail "compose.yml невалиден"
fi
ok "compose.yml валиден"

# 2. Все сервисы определены
SERVICES=$( cd "$COMPOSE_DIR" && docker compose config --services 2>/dev/null )
for svc in postgres kafka producer consumer; do
  if ! echo "$SERVICES" | grep -qx "$svc"; then
    fail "Сервис '$svc' не определён в compose.yml"
  fi
done
ok "Все 4 обязательных сервиса определены"

cd "$COMPOSE_DIR"

# 3. Postgres healthy
PG_HEALTH=$( docker inspect lab04-postgres --format='{{.State.Health.Status}}' 2>/dev/null || echo "missing")
if [ "$PG_HEALTH" = "missing" ]; then
  fail "postgres контейнер не запущен. Выполни: docker compose up --build --wait"
fi
if [ "$PG_HEALTH" != "healthy" ]; then
  fail "postgres не healthy: '$PG_HEALTH'"
fi
ok "postgres: healthy"

# 4. Kafka healthy
KAFKA_HEALTH=$( docker inspect lab04-kafka --format='{{.State.Health.Status}}' 2>/dev/null || echo "missing")
if [ "$KAFKA_HEALTH" = "missing" ]; then
  fail "kafka контейнер не запущен"
fi
if [ "$KAFKA_HEALTH" != "healthy" ]; then
  fail "kafka не healthy: '$KAFKA_HEALTH'"
fi
ok "kafka: healthy"

# 5. Producer и consumer running
for svc in lab04-producer lab04-consumer; do
  STATE=$( docker inspect "$svc" --format='{{.State.Status}}' 2>/dev/null || echo "missing" )
  if [ "$STATE" != "running" ]; then
    fail "$svc не running (state=$STATE)"
  fi
  ok "$svc: running"
done

# 6. Топик user-events существует
TOPICS=$( docker exec lab04-kafka /opt/bitnami/kafka/bin/kafka-topics.sh \
  --bootstrap-server localhost:9092 --list 2>/dev/null || echo "")
if echo "$TOPICS" | grep -qx "user-events"; then
  ok "Kafka топик 'user-events' существует"
else
  fail "Топик 'user-events' не найден. Топики: $TOPICS"
fi

# 7. Данные текут — за 60 сек должно накопиться > 100 строк
echo "[verify] Жду 60 сек для накопления данных в Postgres..."
sleep 60

COUNT=$( docker exec lab04-postgres psql -U events -d events -tA \
  -c "SELECT COUNT(*) FROM events;" 2>/dev/null | tr -d ' ' || echo "0")

if [ -z "$COUNT" ] || ! [[ "$COUNT" =~ ^[0-9]+$ ]]; then
  fail "Не удалось прочитать count из postgres (получено: '$COUNT')"
fi

if [ "$COUNT" -gt 100 ]; then
  ok "В Postgres накопилось $COUNT событий (> 100, pipeline работает)"
else
  fail "За 60 сек только $COUNT событий. Проверь логи producer/consumer."
fi

# 8. Разнообразие event_type
DISTINCT_TYPES=$( docker exec lab04-postgres psql -U events -d events -tA \
  -c "SELECT COUNT(DISTINCT event_type) FROM events;" 2>/dev/null | tr -d ' ' || echo "0")
if [ "$DISTINCT_TYPES" -ge 3 ]; then
  ok "Distinct event_types: $DISTINCT_TYPES (>= 3, генератор работает разнообразно)"
else
  warn "Только $DISTINCT_TYPES типов событий — возможно producer ещё не успел"
fi

echo ""
ok "All checks passed. DE-стенд работает корректно."
