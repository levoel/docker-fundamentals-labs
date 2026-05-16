# LAB-01 expected state

После прохождения всех шагов и **до** очистки в Шаге 7 у тебя должно быть:

## Контейнеры

```
$ docker ps
CONTAINER ID   IMAGE              COMMAND                  CREATED              STATUS              PORTS                    NAMES
xxxxxxxxxxxx   adminer:latest     "entrypoint.sh docke…"   X minutes ago        Up X minutes        0.0.0.0:8080->8080/tcp   adminer
xxxxxxxxxxxx   postgres:16        "docker-entrypoint.s…"   X minutes ago        Up X minutes        0.0.0.0:5432->5432/tcp   pg
```

## Network

```
$ docker network ls
NETWORK ID     NAME         DRIVER    SCOPE
xxxxxxxxxxxx   bridge       bridge    local
xxxxxxxxxxxx   host         host      local
xxxxxxxxxxxx   lab01-net    bridge    local   <-- созданная нами
xxxxxxxxxxxx   none         null      local
```

## Volume

```
$ docker volume ls
DRIVER    VOLUME NAME
local     pgdata
```

## Данные в Postgres

```
$ docker exec pg psql -U postgres -c "SELECT * FROM users;"
 id | name
----+-------
  1 | Alice
(1 row)
```

## После очистки (Шаг 7)

`docker ps -a`, `docker volume ls`, `docker network ls --filter type=custom` — должны быть пустыми (или без следов лабы).
