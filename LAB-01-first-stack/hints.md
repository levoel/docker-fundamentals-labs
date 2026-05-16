# Подсказки к LAB-01

## Шаг 2 — Postgres не запускается

Если `docker logs pg` показывает:

```
Error: Database is uninitialized and superuser password is not specified.
```

— ты забыл `-e POSTGRES_PASSWORD=secret`. Удали контейнер и пересоздай.

## Шаг 4 — почему `--link` deprecated?

Старый `--link` создавал записи в `/etc/hosts` каждого контейнера и переменные окружения вида `PG_PORT_5432_TCP_ADDR`. Это работает только в дефолтной `bridge` сети, не масштабируется, не поддерживает обновления (если линкуемый контейнер пересоздаётся, ссылки протухают). Docker оставил `--link` для совместимости со скриптами 2014 года, но в любых новых сетапах используется user-defined network — у неё встроенный DNS, имена контейнеров автоматически резолвятся в IP.

## Шаг 4 — как Adminer находит Postgres по имени `pg`?

Docker внутри user-defined network запускает embedded DNS сервер на `127.0.0.11`. Когда из контейнера Adminer делается DNS-запрос имени `pg`, этот сервер возвращает IP контейнера Postgres в этой сети. Проверить можно так:

```bash
docker exec adminer cat /etc/resolv.conf
# nameserver 127.0.0.11
docker exec adminer getent hosts pg
# 172.18.0.2      pg
```

## Шаг 5 — где живут данные внутри контейнера?

Postgres-образ кладёт файлы базы в `/var/lib/postgresql/data`. Без volume этот каталог — часть верхнего слоя (writable layer) контейнера. Когда ты делаешь `docker rm`, слой удаляется вместе со всеми изменениями. Volume — это отдельная файловая директория (обычно `/var/lib/docker/volumes/<name>/_data` на хосте), которая монтируется внутрь контейнера и живёт независимо.

## Шаг 6 — bind mount vs named volume?

Есть два способа смонтировать снаружи:

- **named volume** (`-v pgdata:/path`): Docker сам решает, где хранить, ты ссылаешься по имени. Портабельно между хостами, рекомендуется для production-стейта (БД).
- **bind mount** (`-v ./local-dir:/path` или `-v /abs/path:/path`): ты явно указываешь путь на хосте. Удобно для разработки (исходники, конфиги), но привязано к layout файловой системы.

На macOS bind mounts через Docker Desktop/OrbStack тяжелее по производительности из-за виртуализации FS — для Postgres всегда named volume.

## Очистка — почему `docker volume rm` падает?

Если в выводе:

```
Error response from daemon: remove pgdata: volume is in use - [a1b2...]
```

— volume ещё привязан к контейнеру. Удали контейнер сначала:

```bash
docker rm -f pg
docker volume rm pgdata
```

Глобальная очистка всего неиспользуемого (осторожно!):

```bash
docker system prune -a --volumes
```
