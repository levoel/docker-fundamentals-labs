# LAB-03 — Compose-стенд Airflow + Postgres

**Время:** примерно 2.5 часа
**Сложность:** intermediate

## Зачем это нужно

Apache Airflow — основной оркестратор в DE-мире. На любой стажировке тебя попросят локально поднять Airflow для разработки DAG'ов. Раньше это было «установи python, postgres, airflow, инициализируй БД, запусти scheduler и webserver в трёх терминалах». Сейчас: один `docker compose up -d` и стенд работает. Но за этой простотой стоит правильно описанный compose-файл с healthcheck'ами и условными зависимостями — без них при холодном старте webserver попытается ходить в Postgres до того, как тот поднимется, и упадёт.

В этой лабе ты соберёшь compose-стенд **с нуля** (а не возьмёшь оф. yaml на 200 строк), чтобы прочувствовать каждое решение.

## Что узнаешь

- Структура `compose.yml` v2.39: services, networks, volumes, x-anchors
- `depends_on` с `condition: service_healthy` и `service_completed_successfully`
- Init-контейнер: одноразовый сервис для миграций БД и bootstrap-операций
- Healthcheck для Postgres (`pg_isready`) и Airflow (`/health` endpoint)
- Bind mount для DAG'ов: hot reload при разработке
- `docker compose logs`, `docker compose exec`, `docker compose ps`

## Предусловия

- Пройдены LAB-01, LAB-02
- Compose v2.20+ (входит в Docker Engine 28). Проверка: `docker compose version`
- 4 ГБ свободной RAM (Airflow жадный)

## Структура лабы

```
templates/
├── compose.yml                 # каркас с TODO
└── dags/
    ├── .gitkeep
    └── example_dag.py.template # копировать в dags/ на Шаге 8
```

## Шаг 0 — что мы строим

Airflow в LocalExecutor-режиме (без Celery/Redis, всё в одном scheduler'е) состоит из:

1. **postgres** — БД для метаданных Airflow (DAG runs, task instances, ...)
2. **airflow-init** — одноразовый init-job: миграции БД (`airflow db migrate`), создание admin-пользователя
3. **airflow-webserver** — UI на :8080
4. **airflow-scheduler** — запускает DAG'и по расписанию

Зависимости:

```
postgres (healthy)
   └── airflow-init (completed)
         ├── airflow-webserver
         └── airflow-scheduler
```

Все четыре сервиса в одной сети `airflow-net`. Логи Airflow и DAG'и — на bind mount.

## Шаг 1 — каркас compose.yml

Открой `templates/compose.yml`. Заполни сервис postgres:

```yaml
services:
  postgres:
    image: postgres:16-alpine
    container_name: lab03-postgres
    environment:
      POSTGRES_USER: airflow
      POSTGRES_PASSWORD: airflow
      POSTGRES_DB: airflow
    volumes:
      - postgres-data:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U airflow -d airflow"]
      interval: 5s
      timeout: 5s
      retries: 5
      start_period: 10s
    networks:
      - airflow-net

volumes:
  postgres-data:

networks:
  airflow-net:
    driver: bridge
```

Подними только Postgres и проверь healthcheck:

```bash
cd templates/
docker compose up -d postgres
sleep 10
docker compose ps
# postgres ... Up X seconds (healthy)
```

ВНИМАНИЕ: если статус `(health: starting)` дольше 30 сек — что-то не так. Смотри `docker compose logs postgres`.

## Шаг 2 — общий блок настроек Airflow (x-anchor)

Все три airflow-сервиса делят одинаковые env переменные и mount'ы. Чтобы не дублировать — YAML-якорь `x-airflow-common`:

```yaml
x-airflow-common: &airflow-common
  image: apache/airflow:2.10.3-python3.12
  environment:
    AIRFLOW__CORE__EXECUTOR: LocalExecutor
    AIRFLOW__DATABASE__SQL_ALCHEMY_CONN: postgresql+psycopg2://airflow:airflow@postgres:5432/airflow
    AIRFLOW__CORE__LOAD_EXAMPLES: "false"
    AIRFLOW__CORE__FERNET_KEY: "ZmDfcTF7_60GrrY167zsiPd67pEvs0aGOv2oasOM1Pg="
    AIRFLOW__WEBSERVER__SECRET_KEY: "lab03-secret-not-for-prod"
    AIRFLOW__API__AUTH_BACKENDS: "airflow.api.auth.backend.basic_auth"
    AIRFLOW_UID: "${AIRFLOW_UID:-50000}"
  volumes:
    - ./dags:/opt/airflow/dags
    - airflow-logs:/opt/airflow/logs
  networks:
    - airflow-net
  depends_on:
    postgres:
      condition: service_healthy
```

В `volumes:` раздел внизу добавь:

```yaml
volumes:
  postgres-data:
  airflow-logs:
```

Якорь `&airflow-common` — это переиспользуемый блок. Дальше будем подключать его в сервисы через `<<: *airflow-common`.

## Шаг 3 — airflow-init

Init-сервис делает миграции и создаёт юзера `admin/admin`. Запускается **один раз**, потом завершается.

```yaml
  airflow-init:
    <<: *airflow-common
    container_name: lab03-airflow-init
    entrypoint: /bin/bash
    command:
      - -c
      - |
        airflow db migrate
        airflow users create \
          --username admin \
          --password admin \
          --firstname Lab \
          --lastname Admin \
          --role Admin \
          --email admin@example.com || true
    restart: "no"
```

Заметь: `restart: "no"` — это init-job, его не надо перезапускать. `|| true` после `users create` — чтобы повторный запуск не падал из-за «user already exists».

## Шаг 4 — webserver и scheduler

```yaml
  airflow-webserver:
    <<: *airflow-common
    container_name: lab03-airflow-webserver
    command: webserver
    ports:
      - "8080:8080"
    healthcheck:
      test:
        - "CMD-SHELL"
        - "curl --silent --fail http://localhost:8080/health | grep -q healthy || exit 1"
      interval: 15s
      timeout: 10s
      retries: 5
      start_period: 60s
    restart: unless-stopped
    depends_on:
      postgres:
        condition: service_healthy
      airflow-init:
        condition: service_completed_successfully

  airflow-scheduler:
    <<: *airflow-common
    container_name: lab03-airflow-scheduler
    command: scheduler
    healthcheck:
      test: ["CMD", "airflow", "jobs", "check", "--job-type", "SchedulerJob", "--hostname", "$$(hostname)"]
      interval: 15s
      timeout: 10s
      retries: 5
      start_period: 60s
    restart: unless-stopped
    depends_on:
      postgres:
        condition: service_healthy
      airflow-init:
        condition: service_completed_successfully
```

Обрати внимание на двойной `$$` в healthcheck scheduler'а — compose нужно экранировать `$` чтобы он не пытался подставить переменную.

## Шаг 5 — поднимаем стенд

```bash
docker compose up -d
```

Первый старт занимает 3-7 минут (pull образа Airflow ~1 ГБ, миграции БД, генерация конфига). Смотри прогресс:

```bash
# В отдельном терминале
docker compose logs -f airflow-init
```

Ожидаемо в конце логов airflow-init:

```
DB: postgresql+psycopg2://airflow:***@postgres:5432/airflow
[2026-05-15 ...] INFO - Performing upgrade to the metadata database postgresql+psycopg2://airflow:***@postgres:5432/airflow
...
User "admin" created with role "Admin"
```

После того как init завершился — webserver и scheduler начнут стартовать.

Когда всё поднялось:

```bash
docker compose ps
```

Ожидаемо:

```
NAME                       STATUS
lab03-airflow-init         Exited (0)                    <-- init завершился успешно
lab03-airflow-scheduler    Up X minutes (healthy)
lab03-airflow-webserver    Up X minutes (healthy)
lab03-postgres             Up X minutes (healthy)
```

## Шаг 6 — открой Airflow UI

Браузер: http://localhost:8080

Логин/пароль: `admin` / `admin`

Должна открыться страница DAGs (пустая, потому что мы запретили example DAGs через `LOAD_EXAMPLES=false`).

## Шаг 7 — debugging через CLI

```bash
# Подключиться к scheduler контейнеру
docker compose exec airflow-scheduler bash

# Внутри:
airflow info       # версия, БД, executor
airflow dags list  # пусто пока
exit
```

Логи скаффолда:

```bash
docker compose logs --tail=50 airflow-webserver
docker compose logs --tail=50 airflow-scheduler
```

## Шаг 8 — твой первый DAG

Скопируй template в активную папку:

```bash
cp dags/example_dag.py.template dags/hello_de.py
```

`./dags` — это bind mount внутрь `/opt/airflow/dags`. Airflow scheduler сканирует папку каждые 30 секунд (`AIRFLOW__SCHEDULER__DAG_DIR_LIST_INTERVAL`), DAG появится автоматически.

Подожди 30-60 сек, обнови http://localhost:8080 — увидишь DAG `hello_de`.

Запусти DAG через UI: переключатель **off → on**, потом кнопка **Trigger DAG** (▶ в правом верхнем углу).

Через CLI:

```bash
docker compose exec airflow-scheduler airflow dags trigger hello_de
docker compose exec airflow-scheduler airflow dags list-runs -d hello_de
```

Логи запущенной задачи:

```bash
docker compose exec airflow-scheduler bash -lc \
  "ls /opt/airflow/logs/dag_id=hello_de/"
```

## Шаг 9 — остановка и очистка

Graceful stop:

```bash
docker compose stop
```

Контейнеры остановлены, **volumes на месте**. При `docker compose start` стенд поднимется обратно за секунды (миграций уже не будет — init увидит что схема актуальна).

Полная очистка с удалением данных:

```bash
docker compose down -v
```

Флаг `-v` удаляет named volumes (`postgres-data`, `airflow-logs`). Без него volumes остаются, и при следующем `up` Airflow увидит «грязную» БД.

## Если что-то пошло не так

<details>
<summary><b>airflow-init падает с "FATAL: password authentication failed"</b></summary>

В `AIRFLOW__DATABASE__SQL_ALCHEMY_CONN` неправильный пароль или хост. Должно быть `postgres:5432` (имя сервиса!), не `localhost`. Проверь, что compose поднимает Postgres с теми же `POSTGRES_USER/PASSWORD/DB`.

</details>

<details>
<summary><b>Webserver health всегда unhealthy, в логах "connection refused to redis"</b></summary>

Это значит ты случайно поставил `AIRFLOW__CORE__EXECUTOR: CeleryExecutor`. Поставь `LocalExecutor` — для одного-двух DAG'ов хватает за глаза.

</details>

<details>
<summary><b>DAG не появляется в UI через минуту</b></summary>

1. Проверь, что файл лежит в `./dags/` рядом с compose.yml: `ls dags/`
2. Проверь синтаксис: `docker compose exec airflow-scheduler python /opt/airflow/dags/hello_de.py` — должно отработать без ошибок
3. Посмотри логи: `docker compose logs airflow-scheduler | grep -i 'dag_id'`

</details>

<details>
<summary><b>Permission denied: '/opt/airflow/logs/...'</b></summary>

На Linux хост-юзер UID != 50000 (airflow). Установи в `.env`:

```
AIRFLOW_UID=$(id -u)
```

И пересоздай: `docker compose down && docker compose up -d`.

На macOS / OrbStack обычно не проблема — там file sharing работает через виртуализированную FS.

</details>

<details>
<summary><b>"Bind mount failed: not shared from OS X"</b></summary>

В Docker Desktop добавь `./dags` в **Preferences → Resources → File sharing**. В OrbStack этой настройки нет — всё работает из коробки.

</details>

## Дополнительные челленджи

1. Добавь `airflow-cli` сервис с `profiles: ["debug"]` чтобы запускать `airflow info` через `docker compose --profile debug run airflow-cli info`.
2. Замени LocalExecutor на CeleryExecutor + Redis. Сколько сервисов теперь в стенде?
3. Добавь `pgadmin` сервис для просмотра метаданных Airflow напрямую в БД.
4. Напиши DAG который записывает строку в Postgres (тот же postgres, отдельная база) через `PostgresOperator`.
5. Перенеси все переменные в `.env` файл, используй `${VAR}` подстановку в compose.yml. Зачем это надо в команде?

## Что дальше

LAB-04 — capstone: соберёшь стенд из Kafka + Postgres + кастомных producer/consumer на Python. Это уже мини-pipeline, как в реальной DE-работе.
