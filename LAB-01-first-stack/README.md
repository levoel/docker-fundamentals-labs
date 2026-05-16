# LAB-01 — Первый стенд: Postgres + Adminer

**Время:** примерно 1.5 часа
**Сложность:** beginner

## Зачем это нужно

Любая DE-задача начинается с того, что у тебя на машине запущена локальная база. Раньше для этого ставили Postgres через `apt-get` или `brew`, мучились с версиями, держали два-три инстанса для разных проектов. Контейнеры убирают эту боль: один `docker run` — и у тебя изолированный Postgres именно той версии, которая в проде. В этой лабе ты ручками поднимешь Postgres + Adminer (web-UI для базы) **без compose**, чтобы прочувствовать, какие именно вещи compose потом за тебя автоматизирует.

## Что узнаешь

- Как проверить, что Docker Engine установлен и работает
- Чем `docker run` отличается от `docker start`
- Как заглядывать внутрь контейнера через `docker exec`
- Что данные внутри контейнера эфемерны, и зачем нужны named volumes
- Что такое user-defined bridge network и почему `--link` — устаревший механизм
- Как читать `docker logs` и фильтровать вывод

## Предусловия

- macOS, Linux или Windows с WSL2
- Минимум 4 ГБ свободной RAM, 5 ГБ диска
- Терминал с `bash` или `zsh`
- Установленный `curl` для health-проверок

## Шаг 0 — установка container runtime

Выбери один из вариантов:

| Платформа       | Рекомендация         | Ссылка                                                      |
| --------------- | -------------------- | ----------------------------------------------------------- |
| macOS (Apple Silicon) | **OrbStack**    | https://orbstack.dev/download                               |
| macOS (Intel)   | OrbStack или Rancher Desktop | https://rancherdesktop.io/                          |
| Linux           | Docker Engine (нативно) | https://docs.docker.com/engine/install/                  |
| Windows         | Rancher Desktop + WSL2 | https://rancherdesktop.io/                                |

OrbStack лучше Docker Desktop на маках: меньше памяти, быстрее старт, нативный ARM. Rancher Desktop — open source альтернатива.

После установки в терминале:

```bash
docker version
```

Ожидаемый вывод (числа могут отличаться, важно что нет ошибки):

```
Client:
 Version:           28.0.1
 API version:       1.48
 ...
Server: Docker Engine - Community
 Engine:
  Version:          28.0.1
  ...
```

ВНИМАНИЕ: если видишь `Cannot connect to the Docker daemon` — запусти OrbStack/Rancher из приложений и подожди 10 секунд.

## Шаг 1 — hello-world

```bash
docker run hello-world
```

Эта команда:
1. Скачивает образ `hello-world` из Docker Hub (если его нет)
2. Создаёт контейнер из образа
3. Запускает его, контейнер печатает сообщение и завершается

Ожидаемо:

```
Hello from Docker!
This message shows that your installation appears to be working correctly.
...
```

Проверь список **всех** контейнеров (включая остановленные):

```bash
docker ps -a
```

Увидишь строку со статусом `Exited (0)` — нормальное завершение.

## Шаг 2 — поднимаем Postgres

```bash
docker run -d \
  --name pg \
  -e POSTGRES_PASSWORD=secret \
  -p 5432:5432 \
  postgres:16
```

Что делает каждый флаг:

- `-d` — detached, запустить в фоне и вернуть управление
- `--name pg` — человекочитаемое имя контейнера (иначе сгенерируется случайное вроде `competent_bose`)
- `-e POSTGRES_PASSWORD=secret` — переменная окружения, обязательная для образа postgres
- `-p 5432:5432` — пробрасываем порт `5432` хоста в `5432` контейнера
- `postgres:16` — образ:тег

Проверяем что контейнер запущен:

```bash
docker ps
```

Ожидаемо:

```
CONTAINER ID   IMAGE         COMMAND                  CREATED         STATUS         PORTS                    NAMES
a1b2c3d4e5f6   postgres:16   "docker-entrypoint.s…"   5 seconds ago   Up 4 seconds   0.0.0.0:5432->5432/tcp   pg
```

Логи (полезно при отладке):

```bash
docker logs pg | tail -20
```

Ищи строку `database system is ready to accept connections` — Postgres готов.

## Шаг 3 — заходим внутрь контейнера

```bash
docker exec -it pg psql -U postgres -c "SELECT version();"
```

- `exec` — выполнить команду в **уже запущенном** контейнере
- `-it` — интерактивный TTY (нужно для psql, но и для `-c` не помешает)
- `psql -U postgres -c "..."` — однократная SQL-команда

Ожидаемо:

```
                                       version
-----------------------------------------------------------------------------------------
 PostgreSQL 16.x (Debian 16.x-1.pgdg120+1) on aarch64-unknown-linux-gnu, ...
(1 row)
```

Можно зайти и в интерактивный psql:

```bash
docker exec -it pg psql -U postgres
# внутри:
# postgres=# \l   -- список баз
# postgres=# \q   -- выйти
```

## Шаг 4 — Adminer (web UI для базы)

Adminer — это однофайловый PHP-инструмент, в браузере выглядит как pgAdmin/phpMyAdmin, но проще.

Сначала создадим user-defined network, чтобы контейнеры находили друг друга по имени:

```bash
docker network create lab01-net
docker network connect lab01-net pg
```

Теперь Adminer:

```bash
docker run -d \
  --name adminer \
  --network lab01-net \
  -p 8080:8080 \
  adminer:latest
```

ВНИМАНИЕ: НЕ используй `--link pg:db` — это deprecated механизм с Docker 1.9. User-defined networks дают встроенный DNS: контейнеры видят друг друга по `--name`.

Открой в браузере http://localhost:8080. В форме входа:

- System: **PostgreSQL**
- Server: **pg** (имя контейнера в сети!)
- Username: **postgres**
- Password: **secret**
- Database: оставь пустым (или `postgres`)

Нажми **Login** — попадёшь на список баз.

## Шаг 5 — создаём таблицу и теряем данные

В Adminer:
1. Выбери базу `postgres`
2. Нажми **Create table**, имя `users`
3. Поля: `id INTEGER PRIMARY KEY`, `name TEXT`
4. Save
5. Зайди в таблицу, **New item** → вставь две строки

Или из терминала:

```bash
docker exec -it pg psql -U postgres -c "
CREATE TABLE IF NOT EXISTS users (id INT PRIMARY KEY, name TEXT);
INSERT INTO users VALUES (1, 'Alice'), (2, 'Bob');
SELECT * FROM users;
"
```

Теперь убиваем оба контейнера:

```bash
docker rm -f pg adminer
docker ps -a
```

Контейнеров больше нет. Поднимаем Postgres заново:

```bash
docker run -d --name pg --network lab01-net \
  -e POSTGRES_PASSWORD=secret -p 5432:5432 postgres:16

# подожди 5 секунд пока поднимется
sleep 5
docker exec -it pg psql -U postgres -c "SELECT * FROM users;"
```

Ожидаемо:

```
ERROR:  relation "users" does not exist
```

Данные пропали — они жили внутри слоя контейнера, который удалили вместе с `rm -f`.

## Шаг 6 — named volume для постоянного хранения

```bash
docker rm -f pg adminer 2>/dev/null || true
docker volume create pgdata
docker volume ls
```

Поднимаем Postgres с volume:

```bash
docker run -d \
  --name pg \
  --network lab01-net \
  -e POSTGRES_PASSWORD=secret \
  -p 5432:5432 \
  -v pgdata:/var/lib/postgresql/data \
  postgres:16
```

Флаг `-v pgdata:/var/lib/postgresql/data` монтирует named volume `pgdata` в каталог `/var/lib/postgresql/data` внутри контейнера — туда Postgres пишет файлы базы.

```bash
sleep 5
docker exec pg psql -U postgres -c "
CREATE TABLE IF NOT EXISTS users (id INT PRIMARY KEY, name TEXT);
INSERT INTO users VALUES (1, 'Alice');
"
```

А теперь убиваем контейнер и поднимаем заново:

```bash
docker rm -f pg
docker run -d --name pg --network lab01-net \
  -e POSTGRES_PASSWORD=secret -p 5432:5432 \
  -v pgdata:/var/lib/postgresql/data postgres:16

sleep 5
docker exec pg psql -U postgres -c "SELECT * FROM users;"
```

Ожидаемо:

```
 id | name
----+-------
  1 | Alice
(1 row)
```

Данные на месте — они в volume `pgdata`, который пережил удаление контейнера.

## Шаг 7 — очистка

```bash
docker rm -f pg adminer
docker network rm lab01-net
docker volume rm pgdata
```

Проверь что ничего не осталось:

```bash
docker ps -a
docker volume ls
docker network ls
```

В выводе `volume ls` и `network ls` будут только дефолтные системные (`bridge`, `host`, `none` для сетей).

## Если что-то пошло не так

<details>
<summary><b>port is already allocated</b></summary>

Кто-то уже занял 5432 (нативный Postgres на хосте? старый контейнер?). Найди:

```bash
docker ps -a --filter "publish=5432"
lsof -i :5432  # macOS/Linux
```

Убей конфликтующий процесс или используй другой порт: `-p 5433:5432`.

</details>

<details>
<summary><b>Adminer says "could not translate host name 'pg'"</b></summary>

Adminer не в той же сети, что Postgres. Проверь:

```bash
docker network inspect lab01-net
```

В секции `Containers` должны быть оба. Если нет — `docker network connect lab01-net <name>`.

</details>

<details>
<summary><b>Postgres контейнер сразу падает (Exited)</b></summary>

Смотри логи:

```bash
docker logs pg
```

Самая частая причина: забыл `POSTGRES_PASSWORD`. Без него postgres:16 отказывается стартовать.

</details>

<details>
<summary><b>docker: permission denied на Linux</b></summary>

Твой юзер не в группе `docker`:

```bash
sudo usermod -aG docker $USER
newgrp docker  # или перелогинься
```

</details>

## Дополнительные челленджи

1. Поменяй tag `postgres:16` на `postgres:17-alpine` — сравни размер образов: `docker images`. Где экономия?
2. Подключись к Postgres снаружи контейнера через локальный `psql` (если установлен) или `docker run --rm -it postgres:16 psql -h host.docker.internal -U postgres`.
3. Сними дамп базы через `pg_dump`: `docker exec pg pg_dump -U postgres postgres > dump.sql`.
4. Запусти второй Postgres рядом на порту 5433 с другим volume — увидишь, что контейнеры полностью изолированы.

## Что дальше

В следующей лабе ты напишешь свой Dockerfile для маленького Python ETL-приложения и упакуешь его в multi-stage образ под 200 МБ.
