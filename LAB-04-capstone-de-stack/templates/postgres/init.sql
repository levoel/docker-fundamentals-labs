-- LAB-04: схема таблицы events
-- Этот файл выполняется автоматически при ПЕРВОМ старте Postgres контейнера
-- (механизм postgres-образа: /docker-entrypoint-initdb.d/*.sql).

CREATE TABLE IF NOT EXISTS events (
    id          BIGSERIAL PRIMARY KEY,
    event_id    UUID NOT NULL UNIQUE,
    user_id     INTEGER NOT NULL,
    event_type  TEXT NOT NULL,
    ts          TIMESTAMPTZ NOT NULL,
    kafka_offset BIGINT NOT NULL,
    inserted_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_events_ts ON events(ts);
CREATE INDEX IF NOT EXISTS idx_events_type ON events(event_type);
CREATE INDEX IF NOT EXISTS idx_events_user ON events(user_id);

-- Сервисная таблица для healthcheck'а consumer'а (опционально)
CREATE TABLE IF NOT EXISTS consumer_heartbeat (
    consumer_id TEXT PRIMARY KEY,
    last_seen   TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
