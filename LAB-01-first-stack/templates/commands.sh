#!/usr/bin/env bash
# LAB-01 cheatsheet — НЕ запускать как скрипт целиком, выполнять команды последовательно
# по мере прохождения README.md

# Шаг 1 — sanity check
docker version
docker run hello-world
docker ps -a

# Шаг 2 — Postgres
docker run -d --name pg -e POSTGRES_PASSWORD=secret -p 5432:5432 postgres:16
docker ps
docker logs pg | tail -20

# Шаг 3 — exec
docker exec -it pg psql -U postgres -c "SELECT version();"

# Шаг 4 — Adminer через user-defined network
docker network create lab01-net
docker network connect lab01-net pg
docker run -d --name adminer --network lab01-net -p 8080:8080 adminer:latest
# открой http://localhost:8080

# Шаг 5 — потеря данных
docker exec pg psql -U postgres -c "CREATE TABLE users (id INT, name TEXT); INSERT INTO users VALUES (1, 'Alice');"
docker rm -f pg adminer

# Шаг 6 — named volume
docker volume create pgdata
docker run -d --name pg --network lab01-net \
  -e POSTGRES_PASSWORD=secret -p 5432:5432 \
  -v pgdata:/var/lib/postgresql/data postgres:16

# Шаг 7 — очистка
docker rm -f pg adminer
docker network rm lab01-net
docker volume rm pgdata
