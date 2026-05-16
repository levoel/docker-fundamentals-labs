# LAB-02 — Multi-stage Dockerfile для Python ETL

**Время:** примерно 2 часа
**Сложность:** intermediate

## Зачем это нужно

В реальной DE-работе ты пишешь маленькие Python-приложения: ETL-скрипт, FastAPI-микросервис для feature store, обработчик Kafka-сообщений. Эти приложения нужно паковать в Docker-образы и катить в k8s / Airflow KubernetesPodOperator. Naïve Dockerfile с `FROM python:3.13` весит 1.2 ГБ — это огромный pull при каждом деплое и атак-surface на 800 МБ ненужного. В этой лабе ты пройдёшь весь путь от наивного образа до production-ready: multi-stage сборка с wheel-кэшированием, non-root user, healthcheck, BuildKit cache mount.

## Что узнаешь

- Чем `python:3.13` отличается от `python:3.13-slim` и `python:3.13-alpine`
- Как работает multi-stage build и зачем `COPY --from=builder`
- Как создать non-root user (UID 1000) и почему `USER` обязателен в любом продакшене
- Как написать `HEALTHCHECK` так, чтобы Kubernetes не путался
- Что такое `.dockerignore` и почему без него образ собирается на минуту дольше
- BuildKit cache mounts для pip — ускорение rebuild в 5-10 раз

## Предусловия

- Пройдена LAB-01
- Docker Engine с включенным BuildKit (в Docker 28 он включён по умолчанию)
- Базовое знание Python (что такое `requirements.txt`)

## Структура лабы

```
templates/
├── app/
│   ├── main.py            # FastAPI ETL приложение
│   └── requirements.txt   # зависимости
├── Dockerfile             # TODO для студента
└── .dockerignore.template # переименуй в .dockerignore
```

## Шаг 0 — посмотри что делает приложение

Открой `templates/app/main.py`. Маленький FastAPI-сервис:

- `GET /healthz` — для healthcheck, отдаёт `{"status": "ok"}`
- `POST /process` — принимает JSON `{"csv": "a,b\n1,2\n3,4"}`, парсит через pandas, возвращает агрегаты

```bash
cd templates/
# локально (если есть python 3.13)
python -m pip install -r app/requirements.txt
python -m uvicorn app.main:app --host 0.0.0.0 --port 8000
# проверка
curl http://localhost:8000/healthz
```

## Шаг 1 — наивный Dockerfile (FROM python:3.13)

Открой `templates/Dockerfile`. Допиши минимально работающий вариант:

```dockerfile
FROM python:3.13

WORKDIR /app
COPY app/requirements.txt .
RUN pip install -r requirements.txt
COPY app/ .

EXPOSE 8000
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]
```

Собираем:

```bash
docker build -t etl:v1-fat .
docker images etl
```

Ожидаемо (числа примерные):

```
REPOSITORY   TAG       IMAGE ID       CREATED          SIZE
etl          v1-fat    abc123def456   10 seconds ago   1.18GB
```

**1.18 ГБ за hello-world ETL** — это образ `python:3.13` (~1.0 ГБ) + зависимости. Большая часть веса — это `gcc`, `make`, dev headers, документация Debian, `git`, `vim`, и сотни других пакетов которые в runtime не нужны.

Запустим и убедимся что работает:

```bash
docker run -d --name etl1 -p 8000:8000 etl:v1-fat
sleep 3
curl http://localhost:8000/healthz
# {"status":"ok"}
docker rm -f etl1
```

## Шаг 2 — переход на slim (одна строка экономии)

Меняем первую строку:

```dockerfile
FROM python:3.13-slim
```

Сборка и проверка:

```bash
docker build -t etl:v2-slim .
docker images etl
```

Ожидаемо:

```
REPOSITORY   TAG        IMAGE ID       CREATED          SIZE
etl          v2-slim    ...            5 seconds ago    580MB
etl          v1-fat     ...            2 minutes ago    1.18GB
```

Экономия ~600 МБ от одного изменения. `slim` — это минимальный Debian с Python, без `gcc`, без локалей, без документации.

ВНИМАНИЕ: если в `requirements.txt` пакеты с C-расширениями (psycopg2, lxml, numpy без wheel), их сборка упадёт — нет `gcc`. Pandas/FastAPI/uvicorn идут как pre-built wheels для linux/amd64 и linux/arm64, поэтому ставятся нормально.

## Шаг 3 — multi-stage сборка

Идея: используем толстый образ с `gcc` **только** на этапе сборки wheel'ов, а в финальный образ копируем готовые `.whl` файлы.

```dockerfile
# === builder stage: компилируем wheels ===
FROM python:3.13-slim AS builder

# Установим минимум для сборки C-расширений (на случай pandas без wheel)
RUN apt-get update && apt-get install -y --no-install-recommends \
    gcc \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /build
COPY app/requirements.txt .

# Собираем все зависимости в wheel-формат в /wheels
RUN pip wheel --no-cache-dir --wheel-dir /wheels -r requirements.txt

# === runtime stage: чистый slim, ставим из wheels ===
FROM python:3.13-slim AS runtime

WORKDIR /app

# Копируем готовые wheels из builder и ставим без сети
COPY --from=builder /wheels /wheels
COPY app/requirements.txt .
RUN pip install --no-cache-dir --no-index --find-links=/wheels -r requirements.txt \
    && rm -rf /wheels

COPY app/ .

EXPOSE 8000
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]
```

```bash
docker build -t etl:v3-multistage .
docker images etl
```

Ожидаемо:

```
etl    v3-multistage    ...    180MB
etl    v2-slim          ...    580MB
etl    v1-fat           ...    1.18GB
```

Зачем стало меньше? Финальный образ — это только `python:3.13-slim` (~150 МБ) + установленные пакеты. `gcc` остался в builder-стейдже, который **не попадает** в финальный artifact.

## Шаг 4 — non-root user

По умолчанию контейнер запускается от `root` (UID 0). Это опасно: если в приложении уязвимость + кто-то выберется из контейнера через CVE в runtime — он root на хосте (в случае Docker Engine без rootless). В k8s PodSecurityStandards `restricted` запрещает `runAsUser: 0` вообще.

Добавь в runtime стейдж **перед** `COPY app/`:

```dockerfile
# Создаём системного пользователя без shell, UID 1000
RUN groupadd --system --gid 1000 app \
    && useradd --system --uid 1000 --gid app --no-create-home --shell /usr/sbin/nologin app

# Меняем владельца WORKDIR
COPY --chown=app:app app/ .

USER app
```

Полный финальный фрагмент runtime:

```dockerfile
FROM python:3.13-slim AS runtime

WORKDIR /app

COPY --from=builder /wheels /wheels
COPY app/requirements.txt .
RUN pip install --no-cache-dir --no-index --find-links=/wheels -r requirements.txt \
    && rm -rf /wheels

RUN groupadd --system --gid 1000 app \
    && useradd --system --uid 1000 --gid app --no-create-home --shell /usr/sbin/nologin app

COPY --chown=app:app app/ .

USER app

EXPOSE 8000
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]
```

Проверка:

```bash
docker build -t etl:v4-nonroot .
docker run -d --name etl4 -p 8000:8000 etl:v4-nonroot
docker exec etl4 id
# uid=1000(app) gid=1000(app) groups=1000(app)
docker rm -f etl4
```

Если видишь `uid=0(root)` — `USER` не сработал, проверь что он стоит ПОСЛЕ создания юзера.

## Шаг 5 — HEALTHCHECK

```dockerfile
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
  CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://localhost:8000/healthz').status==200 else 1)"
```

Почему `python -c` а не `curl`? В `python:3.13-slim` нет `curl`. Можно поставить через `apt-get install -y curl` — это +5 МБ. Но `python -c` уже доступен (это же python-образ), так что обходимся встроенным.

Проверка:

```bash
docker build -t etl:v5-health .
docker run -d --name etl5 -p 8000:8000 etl:v5-health

# первые 5 секунд — starting
docker ps --filter "name=etl5"
# STATUS: Up 3 seconds (health: starting)

sleep 15
docker ps --filter "name=etl5"
# STATUS: Up 15 seconds (healthy)

docker inspect --format='{{.State.Health.Status}}' etl5
# healthy

docker rm -f etl5
```

## Шаг 6 — .dockerignore

Создай файл `.dockerignore` (или скопируй из `.dockerignore.template`):

```
# VCS
.git
.gitignore
.gitattributes

# Python
__pycache__
*.pyc
*.pyo
*.pyd
.Python
.venv
venv
env
.pytest_cache
.mypy_cache
.ruff_cache
*.egg-info
dist
build

# IDE
.vscode
.idea
*.swp

# OS
.DS_Store
Thumbs.db

# Docker (избегаем рекурсии)
Dockerfile
.dockerignore

# Misc
*.log
README.md
```

Проверь сколько данных уходит в build context:

```bash
# создадим мусор для контраста
mkdir -p __pycache__ .venv
dd if=/dev/zero of=.venv/big.bin bs=1M count=50 2>/dev/null
dd if=/dev/zero of=__pycache__/cache.bin bs=1M count=20 2>/dev/null

# без .dockerignore
mv .dockerignore .dockerignore.disabled 2>/dev/null || true
docker build --no-cache -t etl:v6-no-ignore . 2>&1 | grep "transferring context"
# transferring context: 73.45MB

# с .dockerignore
mv .dockerignore.disabled .dockerignore
docker build --no-cache -t etl:v6-with-ignore . 2>&1 | grep "transferring context"
# transferring context: 4.21kB

# cleanup
rm -rf __pycache__ .venv
```

Разница огромная: 73 МБ vs 4 КБ. На больших проектах с node_modules / cache / dist это разница между «секунда» и «полминуты» на каждом build.

## Шаг 7 — BuildKit cache mount (опционально)

BuildKit умеет монтировать персистентный кэш `pip` между сборками. Перепиши строку с `pip wheel`:

```dockerfile
# builder stage
RUN --mount=type=cache,target=/root/.cache/pip \
    pip wheel --wheel-dir /wheels -r requirements.txt
```

(заметь — убрали `--no-cache-dir`, мы как раз хотим что бы pip использовал кэш).

Первая сборка — медленная как обычно. Меняем версию какого-нибудь пакета в `requirements.txt`, второй раз:

```bash
docker build -t etl:v7-cache .
# Первая сборка
time docker build --no-cache -t etl:v7-cache .  # ~40 секунд

# Меняем версию, например fastapi 0.111 -> 0.112
sed -i.bak 's/fastapi.*/fastapi==0.112.0/' app/requirements.txt
time docker build -t etl:v7-cache .  # ~8 секунд — pip качал не всё, а только diff
```

ВНИМАНИЕ: cache mount работает только с BuildKit (`DOCKER_BUILDKIT=1`, в Docker 28 — по умолчанию). Если использует старый builder — игнорируется без ошибки.

## Шаг 8 — финальная проверка

```bash
docker build -t etl:final .
docker images etl:final --format "table {{.Repository}}:{{.Tag}}\t{{.Size}}"
# REPOSITORY:TAG    SIZE
# etl:final         185MB

docker run -d --name etl-final -p 8000:8000 etl:final
sleep 10

# health
docker inspect --format='{{.State.Health.Status}}' etl-final
# healthy

# user
docker exec etl-final id
# uid=1000(app) ...

# endpoint
curl -s http://localhost:8000/healthz
# {"status":"ok"}

curl -s -X POST http://localhost:8000/process \
  -H "Content-Type: application/json" \
  -d '{"csv":"a,b\n1,2\n3,4\n5,6"}'
# {"rows":3,"sum_a":9,"sum_b":12}

docker rm -f etl-final
```

Запусти `./verify.sh` — должен пройти все проверки.

## Если что-то пошло не так

<details>
<summary><b>pip падает с "error: Microsoft Visual C++ 14.0 is required"</b></summary>

Это не про docker — это локально на Windows вылезает. Внутри docker build на slim тебе нужен gcc, который мы поставили в builder-стейдже.

</details>

<details>
<summary><b>Permission denied при запуске uvicorn под app user</b></summary>

Скорее всего `COPY app/ .` сделал владельцем root, и app не может писать в `/app`. Добавь `--chown=app:app` к COPY или сделай `RUN chown -R app:app /app` перед `USER app`.

</details>

<details>
<summary><b>HEALTHCHECK всегда unhealthy</b></summary>

Проверь руками внутри контейнера:

```bash
docker exec etl-final python -c "import urllib.request; print(urllib.request.urlopen('http://localhost:8000/healthz').read())"
```

Если ошибка — uvicorn ещё не успел запуститься. Увеличь `--start-period=30s`.

</details>

<details>
<summary><b>Образ всё ещё 500+ МБ</b></summary>

Проверь:
1. `FROM python:3.13-slim` (не `:3.13` и не `:3.13-bookworm`)
2. В runtime stage НЕТ `apt-get install gcc` — он только в builder
3. После `pip install` есть `rm -rf /wheels`
4. `docker history etl:final` — посмотри какой слой самый жирный
</details>

## Дополнительные челленджи

1. Замени `python:3.13-slim` на `python:3.13-alpine` — собери и сравни размер. Какие проблемы? (подсказка: musl vs glibc, манивалы pandas)
2. Переведи проект на `uv` (Astral) вместо `pip` — собери с `uv pip install --system`. Сравни время сборки.
3. Добавь второй stage `test` который запускает `pytest` — собери только если тесты прошли.
4. Используй distroless: `FROM gcr.io/distroless/python3-debian12` для runtime — нет shell, образ ~80 МБ. Что сломается? Как дебажить?
5. Добавь Trivy сканирование: `trivy image etl:final` — посмотри CVE. Какие пакеты вызывают critical?

## Что дальше

В LAB-03 ты соберёшь compose-стенд из Airflow + Postgres с healthcheck'ами и зависимостями между сервисами.
