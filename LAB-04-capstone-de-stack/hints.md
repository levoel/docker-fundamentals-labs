# Подсказки к LAB-04

## KRaft vs Zookeeper в двух словах

До Kafka 3.5 каждый кластер требовал отдельный Zookeeper-ансамбль (3-5 нод) для координации брокеров: лидер партиции, ISR, конфиги топиков. Это означало вдвое больше инфры и сетевых хопов.

KRaft = «Kafka Raft» — Kafka сама ведёт metadata log через Raft consensus. С 3.5 KRaft production-ready, с 4.0 (выходит в 2026) — единственный режим, Zookeeper уберут.

Для лабы: один процесс bitnami/kafka с `KAFKA_CFG_PROCESS_ROLES=controller,broker` — combined mode, и controller и broker в одном инстансе. В проде разносят, но для dev-стенда — идеально.

## Listeners — самая частая засада

```yaml
KAFKA_CFG_LISTENERS: "PLAINTEXT://:9092,CONTROLLER://:9093"
KAFKA_CFG_ADVERTISED_LISTENERS: "PLAINTEXT://kafka:9092"
```

- `LISTENERS` — на каких интерфейсах слушать (внутри контейнера). `:9092` означает все интерфейсы.
- `ADVERTISED_LISTENERS` — что Kafka **говорит** клиентам когда они спрашивают «как до тебя достучаться?».

Если в advertised будет `localhost:9092` — producer внутри другого контейнера будет пытаться идти на свой localhost (где Kafka нет) и фейлиться. Поэтому `kafka:9092` — имя сервиса в compose-сети.

Если хочешь подключаться с хоста — добавь второй listener:

```yaml
KAFKA_CFG_LISTENERS: "PLAINTEXT://:9092,CONTROLLER://:9093,EXTERNAL://:29092"
KAFKA_CFG_ADVERTISED_LISTENERS: "PLAINTEXT://kafka:9092,EXTERNAL://localhost:29092"
KAFKA_CFG_LISTENER_SECURITY_PROTOCOL_MAP: "CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT,EXTERNAL:PLAINTEXT"
# + ports: ["29092:29092"]
```

Внутри стенда — `kafka:9092`, с хоста — `localhost:29092`.

## Consumer groups и offset commit

Когда consumer подписывается с `group.id`, Kafka хранит **его текущий offset** в специальном топике `__consumer_offsets`. При перезапуске consumer продолжает с этого offset'а — не теряет сообщения, не дублирует.

Важное правило: **коммить offset ПОСЛЕ записи в БД**, не до. В коде:

```python
# 1. Записали в Postgres
pg.commit()
# 2. Закоммитили offset в Kafka
consumer.commit(msg, asynchronous=False)
```

Если бы порядок был наоборот: упало в момент между commit-offset и pg.commit → перезапуск consumer'а → offset уже сдвинут, событие не обработано, потеряно.

Текущий порядок даёт **at-least-once** семантику: при crash возможно дублирование (то же событие применится дважды). Поэтому в insert SQL стоит `ON CONFLICT (event_id) DO NOTHING` — идемпотентность по `event_id`.

Exactly-once в Kafka возможно через transactions, но это отдельный модуль и сложно настроить.

## Почему `auto.offset.reset=earliest`?

Параметр определяет с какого момента читать **новому** consumer'у (когда нет сохранённого offset для этой group):

- `earliest` — с начала топика (с момента ретеншена)
- `latest` — только новые сообщения после старта consumer'а

Для лабы `earliest` лучше — если запустим consumer вторым (после producer'а уже накидал сообщений) — обработаем всё. В реальных пайплайнах зависит от семантики: для аналитики обычно `earliest`, для realtime alerting — `latest`.

## init.sql и `/docker-entrypoint-initdb.d`

Образ `postgres` имеет встроенный скрипт entrypoint, который при первом старте (когда `/var/lib/postgresql/data` пустой):
1. Запускает `initdb` для создания базы
2. Применяет все `*.sql`, `*.sql.gz`, `*.sh` из `/docker-entrypoint-initdb.d/` в алфавитном порядке
3. Стартует Postgres

**Это работает только при первом старте**. Если volume уже инициализирован — скрипты не запускаются. Чтобы повторно применить — `docker compose down -v && up`.

В проде вместо этого механизма обычно используют миграции (Alembic, Flyway) — они идемпотентны и версионированы.

## Compose profiles

```yaml
kafka-ui:
  profiles: ["debug"]
```

Сервисы с `profiles:` стартуют только если в команде `docker compose` передан соответствующий `--profile`:

- `docker compose up` — стартует postgres, kafka, producer, consumer (без kafka-ui)
- `docker compose --profile debug up` — добавляет kafka-ui

Полезно для опциональных тулзов: kafka-ui, pgadmin, jaeger, prometheus — не нужны в каждом запуске, не должны тормозить тесты.

ВНИМАНИЕ: `docker compose down` тоже принимает `--profile`. Без него профильные сервисы НЕ остановятся.

## `docker compose up --wait`

Compose 2.18+ поддерживает флаг `--wait`: ждёт, пока **все** сервисы с healthcheck'ом станут `healthy`, и сервисы без healthcheck'а — `running`. Если за `--wait-timeout=60s` (default) не дождались — exit code 1.

Идеально для CI: `docker compose up -d --wait && ./run-integration-tests.sh`. Без `--wait` пришлось бы писать loop с retry, что некрасиво.

## Размер консьюмер/продьюсер образов

```bash
docker images lab04-producer lab04-consumer
```

Должно быть около 180-220 МБ:
- producer ~180 МБ (slim + confluent-kafka)
- consumer ~220 МБ (slim + confluent-kafka + libpq + psycopg2-binary)

`confluent-kafka` тянет librdkafka внутри wheel (это C-библиотека от Confluent с интеграцией Kafka). Если использовать чистый `kafka-python` — на 30 МБ меньше, но в 5-10 раз медленнее на throughput (это pure Python implementation).

## Что под капотом healthcheck для Kafka

```yaml
test:
  - "CMD-SHELL"
  - "/opt/bitnami/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list >/dev/null 2>&1"
```

`kafka-topics.sh` — admin-инструмент. Команда `--list` подключается к брокеру и спрашивает список топиков (это требует чтения metadata из контроллера). Если получили список — брокер и controller-кворум работают.

Альтернатива — `nc -z localhost 9092`, но это только проверяет, что TCP-порт открыт. Не проверяет, что Kafka действительно готова (она может занять 10+ сек на initializing metadata после открытия порта).

## Чистка локального диска

После активной работы с лабами скапливается куча оверхеда. Раз в неделю:

```bash
# Безопасно: удаляет только то что точно не используется
docker system prune

# Агрессивно: удаляет ВСЕ остановленные контейнеры, неиспользуемые images, build cache
docker system prune -a

# С volumes: удаляет также unused named volumes (ОСТОРОЖНО — потеря данных)
docker system prune -a --volumes
```

На моей машине `docker system prune -a` после месяца разработки освобождает 20-40 ГБ.
