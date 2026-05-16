# Подсказки к LAB-03

## Что вообще такое x-anchor (`x-airflow-common: &name`)?

YAML-фича: ключ начинающийся с `x-` Compose игнорирует как сервис, но позволяет сохранить блок и переиспользовать через `<<: *name` (merge). Это чистый YAML, не Compose-расширение.

```yaml
x-airflow-common: &airflow-common
  image: apache/airflow:...
  environment: {...}

services:
  webserver:
    <<: *airflow-common        # подмержить весь блок
    command: webserver         # добавить/переопределить поля
```

Эквивалент без якоря — копипаста image и env в каждый из трёх сервисов.

## Чем `depends_on: service_healthy` лучше `depends_on: service_started`?

`service_started` — compose ждёт пока контейнер просто запустился (PID 1 жив). Не значит, что приложение готово принимать запросы. Postgres-контейнер «started» через 2 секунды, но БД готова только через 8-10. Если webserver попытается подключиться в этот зазор — упадёт.

`service_healthy` — compose ждёт пока healthcheck вернёт `healthy`. Это полноценный сигнал готовности.

`service_completed_successfully` — для одноразовых init-jobs: ждать пока контейнер завершится с exit code 0.

## Почему `AIRFLOW__CORE__FERNET_KEY` хардкоженный?

Это ключ шифрования паролей в Connections (DB credentials Airflow хранит в своей БД). В лабе хардкоженный для воспроизводимости. В проде — генерируй уникальный (`python -c "from cryptography.fernet import Fernet; print(Fernet.generate_key())"`) и храни в Secret Manager / Vault / k8s Secret.

Если потерять Fernet key — все Connections станут нечитаемыми, придётся пересоздавать.

## Почему scheduler healthcheck такой странный?

```yaml
test:
  - "CMD-SHELL"
  - 'airflow jobs check --job-type SchedulerJob --hostname "$${HOSTNAME}"'
```

Здесь:
- `CMD-SHELL` (а не `CMD`) — запуск через `/bin/sh -c`, чтобы работала подстановка `$HOSTNAME`
- `$${HOSTNAME}` — двойной `$` чтобы compose не пытался подставить переменную из своего окружения. После compose-парсинга останется `$HOSTNAME`, который уже подставит shell внутри контейнера.

Команда `airflow jobs check` проверяет в БД, есть ли активная запись SchedulerJob с этим hostname'ом. Если scheduler упал — запись становится stale, команда возвращает non-zero, healthcheck fail.

## LocalExecutor vs CeleryExecutor vs KubernetesExecutor

- **LocalExecutor**: все task'и в подпроцессах scheduler-процесса. Один scheduler — bottleneck. Для разработки и маленьких сетапов. **Используем здесь.**
- **CeleryExecutor**: task'и идут через Celery+Redis. Можно горизонтально масштабировать worker'ов. Стенд: +Redis, +1-N worker контейнеров. Для теамплейчных продов.
- **KubernetesExecutor**: каждая task — отдельный k8s Pod. Серверы не нужны заранее, scale-to-zero. Для облачных продов.

## Bind mount `./dags` — как Airflow видит изменения?

Bind mount `./dags:/opt/airflow/dags` означает: каталог на хосте напрямую виден внутри контейнера. Никаких копирований, никакого делея.

Scheduler каждые `AIRFLOW__SCHEDULER__DAG_DIR_LIST_INTERVAL` (по умолчанию 300 сек, мы поставили 30 для быстрого feedback в лабе) сканирует папку, парсит новые/изменённые `.py` файлы и обновляет реестр DAG'ов в БД.

Если меняешь DAG и хочешь увидеть результат немедленно — в UI кнопка Refresh DAGs в Admin.

## Куда уходят логи?

Логи task'ов:
- `airflow-logs:/opt/airflow/logs/dag_id=<dag>/run_id=<run>/task_id=<task>/attempt=N.log` (внутри volume)
- Из UI Airflow читает их через scheduler (поэтому scheduler должен видеть тот же volume)
- В UI: Graph view → клик на task → Log tab

Логи scheduler/webserver самих:
- На stdout/stderr контейнера → `docker compose logs airflow-scheduler`

## Что менять для production?

1. **Fernet key и secret key** — в env из секретов
2. **DB credentials** — не хардкод, через env / secrets
3. **Образ pin'нуть до SHA**, не до тега (`@sha256:...`)
4. **CeleryExecutor** для масштабирования
5. **Persistent storage** для логов (не volume, а S3/MinIO через remote logging)
6. **TLS** на webserver (через reverse-proxy типа nginx/traefik)
7. **Resource limits** на контейнеры (mem_limit, cpus)
8. **AIRFLOW__WEBSERVER__AUTH_BACKEND** — не basic auth, а OAuth/OIDC

## Почему compose v2 а не v1?

Compose v1 (Python, `docker-compose`) официально deprecated с 2023. v2 (Go, `docker compose` — пробел!) встроена в Docker CLI 23+. Все примеры в курсе на v2.

Отличия:
- Команда: `docker compose` (с пробелом) вместо `docker-compose`
- Файл: `compose.yml` (новое имя, без `docker-`) или `docker-compose.yml` (поддерживается для совместимости)
- Profiles, depends_on conditions, includes — только в v2

Чтобы проверить версию: `docker compose version` (не `docker-compose --version`).
