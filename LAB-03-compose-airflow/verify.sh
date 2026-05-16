#!/usr/bin/env bash
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
fail() { echo -e "${RED}[FAIL]${NC} $1"; exit 1; }
ok()   { echo -e "${GREEN}[OK]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }

# Можно запускать из корня лабы или из templates/
COMPOSE_DIR="templates"
if [ -f "compose.yml" ] && [ ! -f "templates/compose.yml" ]; then
  COMPOSE_DIR="."
fi

if [ ! -f "$COMPOSE_DIR/compose.yml" ]; then
  fail "compose.yml не найден ни в $(pwd) ни в $(pwd)/templates"
fi

echo "=== LAB-03 verify (compose dir: $COMPOSE_DIR) ==="

# 1. compose.yml валиден
if ! ( cd "$COMPOSE_DIR" && docker compose config --quiet ) ; then
  fail "compose.yml невалиден (см. вывод выше)"
fi
ok "compose.yml валиден"

# 2. Все 4 сервиса определены
SERVICES=$( cd "$COMPOSE_DIR" && docker compose config --services 2>/dev/null )
for svc in postgres airflow-init airflow-webserver airflow-scheduler; do
  if ! echo "$SERVICES" | grep -qx "$svc"; then
    fail "Сервис '$svc' не определён в compose.yml"
  fi
done
ok "Все 4 сервиса определены: postgres, airflow-init, airflow-webserver, airflow-scheduler"

# 3. Сервисы запущены и healthy (если стенд должен быть поднят)
cd "$COMPOSE_DIR"

# postgres
PG_STATUS=$( docker compose ps --format json 2>/dev/null | grep -o '"Name":"[^"]*postgres[^"]*"[^}]*"Health":"[^"]*"' | grep -o '"Health":"[^"]*"' | head -1 || echo "")
if echo "$PG_STATUS" | grep -q "healthy"; then
  ok "postgres: healthy"
else
  # fallback на pg_isready через docker exec
  if docker compose exec -T postgres pg_isready -U airflow -d airflow > /dev/null 2>&1; then
    ok "postgres: pg_isready OK"
  else
    fail "postgres не healthy. Запусти: docker compose up -d"
  fi
fi

# airflow-init должен завершиться с exit 0
INIT_STATE=$( docker compose ps -a --format '{{.Service}} {{.State}}' | grep airflow-init || echo "")
if echo "$INIT_STATE" | grep -qiE "exit.* 0|exited \(0\)"; then
  ok "airflow-init: завершился успешно (exit 0)"
else
  warn "airflow-init: '$INIT_STATE' (если ещё running — подожди, миграции могут занять до 2 мин)"
fi

# webserver healthy
WS_HEALTH=$( docker inspect lab03-airflow-webserver --format='{{.State.Health.Status}}' 2>/dev/null || echo "missing")
if [ "$WS_HEALTH" = "healthy" ]; then
  ok "airflow-webserver: healthy"
elif [ "$WS_HEALTH" = "missing" ]; then
  fail "airflow-webserver контейнер не запущен"
else
  fail "airflow-webserver: $WS_HEALTH (подожди до 90 сек после up)"
fi

# scheduler healthy
SCH_HEALTH=$( docker inspect lab03-airflow-scheduler --format='{{.State.Health.Status}}' 2>/dev/null || echo "missing")
if [ "$SCH_HEALTH" = "healthy" ]; then
  ok "airflow-scheduler: healthy"
elif [ "$SCH_HEALTH" = "missing" ]; then
  fail "airflow-scheduler контейнер не запущен"
else
  fail "airflow-scheduler: $SCH_HEALTH"
fi

# 4. HTTP проверка webserver'а
if command -v curl > /dev/null 2>&1; then
  HEALTH_JSON=$( curl -s http://localhost:8080/health || echo "")
  if echo "$HEALTH_JSON" | grep -q '"healthy"'; then
    ok "http://localhost:8080/health -> healthy"
  else
    fail "http://localhost:8080/health не вернул healthy. Ответ: $HEALTH_JSON"
  fi
fi

# 5. DAG hello_de присутствует (если студент уже скопировал)
if [ -f "dags/hello_de.py" ]; then
  # Подождём чтобы scheduler успел его подхватить
  DAG_LIST=$( docker compose exec -T airflow-scheduler airflow dags list 2>/dev/null | grep -E "^hello_de\s" || echo "")
  if [ -n "$DAG_LIST" ]; then
    ok "DAG 'hello_de' зарегистрирован в Airflow"
  else
    warn "DAG hello_de.py есть в файлах, но ещё не подхватился scheduler'ом (подожди 30 сек)"
  fi
else
  warn "DAG hello_de.py не создан. Скопируй из dags/example_dag.py.template (Шаг 8)."
fi

echo ""
ok "All required checks passed"
