"""LAB-04 — Kafka consumer.

Читает сообщения из Kafka топика и пишет в Postgres.

Env:
  KAFKA_BOOTSTRAP    адрес брокера (default kafka:9092)
  KAFKA_TOPIC        имя топика (default user-events)
  KAFKA_GROUP_ID     consumer group (default de-stack-consumer)
  POSTGRES_DSN       postgresql://user:pass@host:port/db
"""
from __future__ import annotations

import json
import os
import signal
import sys
import time
from datetime import datetime

import psycopg2
from confluent_kafka import Consumer, KafkaError, KafkaException

BOOTSTRAP = os.environ.get("KAFKA_BOOTSTRAP", "kafka:9092")
TOPIC = os.environ.get("KAFKA_TOPIC", "user-events")
GROUP_ID = os.environ.get("KAFKA_GROUP_ID", "de-stack-consumer")
PG_DSN = os.environ.get("POSTGRES_DSN", "postgresql://events:events@postgres:5432/events")

_stop = False


def _signal_handler(signum, frame):  # noqa: ARG001
    global _stop
    print(f"[consumer] received signal {signum}, shutting down", flush=True)
    _stop = True


def _connect_pg_with_retry(max_attempts: int = 30):
    """Postgres может быть ещё не готов на старте, ретраим."""
    for attempt in range(1, max_attempts + 1):
        try:
            conn = psycopg2.connect(PG_DSN)
            conn.autocommit = False
            print(f"[consumer] connected to Postgres (attempt {attempt})", flush=True)
            return conn
        except psycopg2.OperationalError as e:
            print(f"[consumer] pg not ready, retry {attempt}/{max_attempts}: {e}", flush=True)
            time.sleep(2)
    raise RuntimeError("Failed to connect to Postgres after retries")


def main() -> int:
    signal.signal(signal.SIGTERM, _signal_handler)
    signal.signal(signal.SIGINT, _signal_handler)

    pg = _connect_pg_with_retry()

    consumer = Consumer({
        "bootstrap.servers": BOOTSTRAP,
        "group.id": GROUP_ID,
        "auto.offset.reset": "earliest",
        "enable.auto.commit": False,  # коммитим вручную после успешной записи
    })
    consumer.subscribe([TOPIC])
    print(f"[consumer] subscribed to {TOPIC}, group_id={GROUP_ID}", flush=True)

    processed = 0
    insert_sql = """
        INSERT INTO events (event_id, user_id, event_type, ts, kafka_offset)
        VALUES (%s, %s, %s, %s, %s)
        ON CONFLICT (event_id) DO NOTHING
    """

    try:
        while not _stop:
            msg = consumer.poll(timeout=1.0)
            if msg is None:
                continue
            if msg.error():
                if msg.error().code() == KafkaError._PARTITION_EOF:
                    continue
                raise KafkaException(msg.error())

            try:
                payload = json.loads(msg.value().decode("utf-8"))
                ts = datetime.fromisoformat(payload["ts"])
                with pg.cursor() as cur:
                    cur.execute(
                        insert_sql,
                        (
                            payload["event_id"],
                            payload["user_id"],
                            payload["event_type"],
                            ts,
                            msg.offset(),
                        ),
                    )
                pg.commit()
                # Коммитим оффсет ПОСЛЕ успешной записи в БД
                consumer.commit(msg, asynchronous=False)
                processed += 1
                if processed % 25 == 0:
                    print(f"[consumer] processed={processed} last_offset={msg.offset()}", flush=True)
            except Exception as e:
                pg.rollback()
                print(f"[consumer] failed to process offset={msg.offset()}: {e}", flush=True)
                # В реальном проекте — DLQ. Для лабы просто пропускаем.
                consumer.commit(msg, asynchronous=False)
    finally:
        print(f"[consumer] shutting down, total processed={processed}", flush=True)
        consumer.close()
        pg.close()

    return 0


if __name__ == "__main__":
    sys.exit(main())
