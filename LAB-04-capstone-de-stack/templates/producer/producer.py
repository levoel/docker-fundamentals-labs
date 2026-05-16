"""LAB-04 — Kafka producer.

Генерирует синтетические user events и публикует в Kafka топик.

Env:
  KAFKA_BOOTSTRAP    адрес брокера (default kafka:9092)
  KAFKA_TOPIC        имя топика (default user-events)
  EVENTS_PER_SEC     события в секунду (default 5)
"""
from __future__ import annotations

import json
import os
import random
import signal
import sys
import time
import uuid
from datetime import datetime, timezone

from confluent_kafka import Producer

BOOTSTRAP = os.environ.get("KAFKA_BOOTSTRAP", "kafka:9092")
TOPIC = os.environ.get("KAFKA_TOPIC", "user-events")
RATE = float(os.environ.get("EVENTS_PER_SEC", "5"))
EVENT_TYPES = ("click", "scroll", "purchase", "signup", "logout")

_stop = False


def _signal_handler(signum, frame):  # noqa: ARG001
    global _stop
    print(f"[producer] received signal {signum}, shutting down", flush=True)
    _stop = True


def _delivery(err, msg):
    if err is not None:
        print(f"[producer] delivery failed: {err}", flush=True)
    # При успехе — молчим, иначе логи захлёбываются (5 событий/сек)


def _make_event() -> dict:
    # Веса подобраны чтобы click был самым частым, logout — самым редким
    event_type = random.choices(
        EVENT_TYPES,
        weights=[50, 25, 12, 8, 5],
        k=1,
    )[0]
    return {
        "event_id": str(uuid.uuid4()),
        "user_id": random.randint(1, 1000),
        "event_type": event_type,
        "ts": datetime.now(timezone.utc).isoformat(),
    }


def main() -> int:
    signal.signal(signal.SIGTERM, _signal_handler)
    signal.signal(signal.SIGINT, _signal_handler)

    config = {
        "bootstrap.servers": BOOTSTRAP,
        "client.id": "lab04-producer",
        "linger.ms": "10",
        "acks": "all",
    }
    print(f"[producer] connecting to {BOOTSTRAP}, topic={TOPIC}, rate={RATE}/s", flush=True)
    producer = Producer(config)

    interval = 1.0 / RATE if RATE > 0 else 0.2
    sent = 0
    while not _stop:
        event = _make_event()
        producer.produce(
            TOPIC,
            key=str(event["user_id"]).encode("utf-8"),
            value=json.dumps(event).encode("utf-8"),
            on_delivery=_delivery,
        )
        # poll(0) — обработать callbacks, не блокировать
        producer.poll(0)
        sent += 1
        if sent % 50 == 0:
            print(f"[producer] sent={sent}", flush=True)
        time.sleep(interval)

    print(f"[producer] flushing... total sent={sent}", flush=True)
    producer.flush(timeout=10)
    return 0


if __name__ == "__main__":
    sys.exit(main())
