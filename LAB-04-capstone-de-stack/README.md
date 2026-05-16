# LAB-04 — Capstone: полный DE-стенд Kafka + Postgres + streaming consumer

**Время:** примерно 3 часа
**Сложность:** intermediate

## Зачем это нужно

Это capstone курса. Все три предыдущих лабы складываются в один настоящий мини-pipeline:
- Producer (Python) генерит синтетические user events (clicks, signups, purchases) и публикует в Kafka
- Kafka (KRaft mode, без Zookeeper) принимает события
- Consumer (Python) читает топик и пишет в Postgres
- Kafka-UI (optional, через profile) — визуализация топиков

В реальной DE-работе ты будешь поднимать такие стенды постоянно: для отладки нового пайплайна перед деплоем в Kubernetes, для воспроизведения багов с прода, для онбординга новых членов команды.

## Что узнаешь

- Kafka KRaft mode (без отдельного Zookeeper кластера — Kafka 3.5+)
- Как publisher и consumer обмениваются данными через брокер
- Consumer group offsets: что происходит, если consumer упал и поднялся
- Compose profiles — опциональные сервисы (kafka-ui)
- Healthcheck для Kafka через `kafka-topics.sh`
- `docker compose up --wait` — ждать пока стенд станет полностью готов

## Предусловия

- Пройдены LAB-01, LAB-02, LAB-03
- 6 ГБ свободной RAM (Kafka + Postgres + 2 Python контейнера + UI)
- Базовое понимание pub-sub (топики, партиции, оффсеты)

## Структура лабы

```
templates/
├── compose.yml                    # каркас стенда
├── postgres/
│   └── init.sql                   # CREATE TABLE events (исполняется при первом старте)
├── producer/
│   ├── Dockerfile                 # multi-stage
│   ├── requirements.txt
│   └── producer.py                # генерит события каждые 200 мс
└── consumer/
    ├── Dockerfile
    ├── requirements.txt
    └── consumer.py                # читает Kafka, пишет в Postgres
```

## Шаг 0 — глянь код producer/consumer

```bash
cd templates/
cat producer/producer.py | head -40
cat consumer/consumer.py | head -40
cat postgres/init.sql
```

Producer:
- Подключается к `kafka:9092` (внутрисетевой адрес)
- Каждые 200 мс публикует событие `{user_id, event_type, ts}` в топик `user-events`
- Топ-5 типов событий: click, signup, purchase, logout, scroll

Consumer:
- Подключается к Kafka и к Postgres
- Subscribe к `user-events`, consumer-group `de-stack-consumer`
- Каждое полученное сообщение пишет в `events` таблицу

`postgres/init.sql` — выполняется автоматически при **первом** старте Postgres-контейнера (потому что лежит в `/docker-entrypoint-initdb.d/`).

## Шаг 1 — собираем producer и consumer образы

Dockerfile producer'а уже написан (multi-stage по образцу LAB-02). Студент проверяет:

```bash
docker build -t lab04-producer:latest -f producer/Dockerfile .
docker build -t lab04-consumer:latest -f consumer/Dockerfile .
docker images lab04-producer lab04-consumer
```

Ожидаемые размеры: < 200 МБ каждый (slim + multi-stage).

## Шаг 2 — допиши compose.yml

Открой `templates/compose.yml`. Каркас содержит TODO для четырёх сервисов: kafka, postgres, producer, consumer (+ опционально kafka-ui).

### postgres

```yaml
  postgres:
    image: postgres:16-alpine
    container_name: lab04-postgres
    environment:
      POSTGRES_USER: events
      POSTGRES_PASSWORD: events
      POSTGRES_DB: events
    volumes:
      - postgres-data:/var/lib/postgresql/data
      - ./postgres/init.sql:/docker-entrypoint-initdb.d/init.sql:ro
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U events -d events"]
      interval: 5s
      timeout: 5s
      retries: 5
      start_period: 10s
    networks: [de-net]
    restart: unless-stopped
```

Bind mount `./postgres/init.sql:/docker-entrypoint-initdb.d/init.sql:ro` — `:ro` делает read-only внутри контейнера, безопаснее.

### kafka (KRaft mode)

KRaft — это режим Kafka без Zookeeper, где брокер сам ведёт metadata log. С Kafka 3.5 — production-ready и рекомендуемый. Один процесс, одна машина — всё проще для локального стенда.

```yaml
  kafka:
    image: bitnami/kafka:3.8
    container_name: lab04-kafka
    environment:
      # KRaft mode (single node combined controller+broker)
      KAFKA_CFG_NODE_ID: "0"
      KAFKA_CFG_PROCESS_ROLES: "controller,broker"
      KAFKA_CFG_CONTROLLER_QUORUM_VOTERS: "0@kafka:9093"
      KAFKA_CFG_LISTENERS: "PLAINTEXT://:9092,CONTROLLER://:9093"
      KAFKA_CFG_ADVERTISED_LISTENERS: "PLAINTEXT://kafka:9092"
      KAFKA_CFG_LISTENER_SECURITY_PROTOCOL_MAP: "CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT"
      KAFKA_CFG_CONTROLLER_LISTENER_NAMES: "CONTROLLER"
      KAFKA_CFG_INTER_BROKER_LISTENER_NAME: "PLAINTEXT"
      KAFKA_CFG_AUTO_CREATE_TOPICS_ENABLE: "true"
      ALLOW_PLAINTEXT_LISTENER: "yes"
    volumes:
      - kafka-data:/bitnami/kafka
    healthcheck:
      test:
        - "CMD-SHELL"
        - "/opt/bitnami/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list >/dev/null 2>&1"
      interval: 10s
      timeout: 10s
      retries: 10
      start_period: 30s
    networks: [de-net]
    restart: unless-stopped
```

ВНИМАНИЕ: мы НЕ пробрасываем 9092 на хост — стенд самодостаточен, общение producer/consumer/UI идёт по внутренней сети. Если нужно подключаться с хоста — добавь `ports: ["9092:9092"]` И измени `ADVERTISED_LISTENERS` (это отдельная тема).

### producer и consumer

```yaml
  producer:
    image: lab04-producer:latest
    container_name: lab04-producer
    environment:
      KAFKA_BOOTSTRAP: "kafka:9092"
      KAFKA_TOPIC: "user-events"
      EVENTS_PER_SEC: "5"
    networks: [de-net]
    restart: unless-stopped
    depends_on:
      kafka:
        condition: service_healthy

  consumer:
    image: lab04-consumer:latest
    container_name: lab04-consumer
    environment:
      KAFKA_BOOTSTRAP: "kafka:9092"
      KAFKA_TOPIC: "user-events"
      KAFKA_GROUP_ID: "de-stack-consumer"
      POSTGRES_DSN: "postgresql://events:events@postgres:5432/events"
    networks: [de-net]
    restart: unless-stopped
    depends_on:
      kafka:
        condition: service_healthy
      postgres:
        condition: service_healthy
```

### kafka-ui (optional через profile)

```yaml
  kafka-ui:
    image: provectuslabs/kafka-ui:v0.7.2
    container_name: lab04-kafka-ui
    profiles: ["debug"]
    environment:
      KAFKA_CLUSTERS_0_NAME: "lab04"
      KAFKA_CLUSTERS_0_BOOTSTRAPSERVERS: "kafka:9092"
      DYNAMIC_CONFIG_ENABLED: "true"
    ports:
      - "8081:8080"
    networks: [de-net]
    depends_on:
      kafka:
        condition: service_healthy
```

Сервисы в `profiles:` стартуют только если профиль активен: `docker compose --profile debug up -d`. Без флага — стенд работает без kafka-ui.

### volumes и networks

```yaml
volumes:
  postgres-data:
  kafka-data:

networks:
  de-net:
    driver: bridge
```

## Шаг 3 — запуск стенда

```bash
docker compose up --build --wait
```

Флаг `--wait` ждёт пока все сервисы (с healthcheck'ами) станут healthy. Если какой-то не стал за 60 сек — exit с кодом 1.

Ожидаемое время: 60-90 сек на холодный старт.

```bash
docker compose ps
```

Все четыре сервиса (kafka, postgres, producer, consumer) — `Up X seconds`. У kafka и postgres — `(healthy)`. У producer/consumer healthcheck не настроен (это long-running scripts без HTTP endpoint), но они должны быть `Up`.

## Шаг 4 — проверка что данные текут

Подожди 30 секунд:

```bash
sleep 30
docker compose exec -T postgres psql -U events -d events -c "SELECT COUNT(*) FROM events;"
```

Ожидаемо:

```
 count
-------
   147
(1 row)
```

При rate 5 событий/сек за 30 секунд — 150 +/- маленькая дельта. Проверь типы событий:

```bash
docker compose exec -T postgres psql -U events -d events -c "
SELECT event_type, COUNT(*) FROM events GROUP BY event_type ORDER BY 2 DESC;
"
```

```
 event_type | count
------------+-------
 click      |    65
 scroll     |    30
 purchase   |    25
 signup     |    18
 logout     |     9
```

Логи consumer'а:

```bash
docker compose logs --tail=20 consumer
```

Должны быть строки вида `[consumer] persisted event ... offset=N`.

## Шаг 5 — kafka-ui (если хочешь)

```bash
docker compose --profile debug up -d kafka-ui
```

Открой http://localhost:8081, увидишь:
- Cluster `lab04`
- Topics → `user-events` (1 партиция, X тысяч сообщений)
- Live tail — поток сообщений в реальном времени
- Consumers → `de-stack-consumer` с current offset

## Шаг 6 — тест на устойчивость consumer'а

Останови consumer на 30 секунд:

```bash
docker compose stop consumer
sleep 30
# Producer всё это время продолжает писать в kafka
# Запускаем consumer обратно
docker compose start consumer
```

Подожди ещё 10 секунд и посмотри:

```bash
docker compose logs --tail=50 consumer
```

Сразу после старта должны увидеть пачку сообщений — consumer догоняет накопленный лаг. Это работа Kafka consumer groups: оффсет хранится в самой Kafka (внутренний топик `__consumer_offsets`), при перезапуске consumer продолжает с того места, где остановился.

Проверь итоговое количество:

```bash
docker compose exec -T postgres psql -U events -d events -c "SELECT COUNT(*) FROM events;"
```

Цифра должна расти без пропусков — все события из downtime обработаны.

## Шаг 7 — полная остановка

```bash
docker compose --profile debug down -v
```

`--profile debug` тут нужен чтобы down корректно удалил kafka-ui (без флага profile down его не трогает). `-v` — снести volumes с данными.

## Если что-то пошло не так

<details>
<summary><b>Kafka контейнер сразу падает</b></summary>

Смотри логи:

```bash
docker compose logs kafka
```

Типичные причины:
- Volume `kafka-data` от старого запуска с другим cluster.id. Удали: `docker compose down -v && docker compose up -d`
- Не хватает памяти: KRaft требует минимум 1 ГБ. Дай Docker'у больше RAM в настройках OrbStack/Rancher.

</details>

<details>
<summary><b>Producer / consumer не подключаются: "kafka:9092 is not reachable"</b></summary>

1. Проверь, что они в одной сети с kafka: `docker network inspect lab04-de-net`
2. Проверь, что kafka healthy: `docker inspect lab04-kafka --format='{{.State.Health.Status}}'`
3. Проверь `KAFKA_CFG_ADVERTISED_LISTENERS=PLAINTEXT://kafka:9092` — должен быть именно `kafka:9092` (имя сервиса), не `localhost`

</details>

<details>
<summary><b>В postgres 0 строк через минуту</b></summary>

1. Проверь логи producer'а — действительно ли он шлёт: `docker compose logs producer | head -20`
2. Проверь логи consumer'а на ошибки записи в БД: `docker compose logs consumer | grep -i error`
3. Подключись и посмотри схему: `docker compose exec postgres psql -U events -d events -c "\dt"` — таблица events должна быть

</details>

<details>
<summary><b>"ConsumerError: Subscribed topic not available"</b></summary>

Топик ещё не создан. Producer создаёт его автоматически при первом publish (мы включили `AUTO_CREATE_TOPICS_ENABLE=true`). Подожди 5-10 сек после старта producer'а.

</details>

## Дополнительные челленджи

1. **Idempotent consumer**: добавь `INSERT ... ON CONFLICT (event_id) DO NOTHING`, чтобы повторная обработка одного и того же offset не создавала дубликатов.
2. **Аналитика в реальном времени**: добавь сервис с маленьким HTTP-эндпоинтом который читает из Postgres и отдаёт `{events_last_minute, top_event_type}` JSON. Подключи через compose.
3. **Multi-partition топик**: создай топик с 3 партициями вручную (`kafka-topics.sh --create`), запусти 3 инстанса consumer'а в одной consumer-group. Что произойдёт?
4. **Schema Registry**: подними confluentinc/schema-registry рядом, переведи producer на Avro формат.
5. **Trivy scan**: `trivy image lab04-producer:latest` — какие CVE? Поправь Dockerfile (обнови base, обнови deps) — получи clean скан.
6. **Resource limits**: добавь `mem_limit: 512m` и `cpus: 0.5` на consumer и producer. Поведёт ли себя стенд иначе?

## Что дальше

Ты пройдя этот capstone научился собирать локальный DE-стенд с нуля. Этот же подход (compose с healthcheck'ами + bind mount для кода + named volumes для данных) ты будешь использовать каждый день на работе — для разработки DAG'ов, прототипирования pipeline'ов, воспроизведения багов. Следующий шаг в курсе — модуль про testing с testcontainers и GitHub Actions, где тот же compose превращается в инфру для интеграционных тестов в CI.
