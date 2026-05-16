# Подсказки к LAB-02

## Почему слои Docker имеют значение

Каждая инструкция `RUN`, `COPY`, `ADD` создаёт новый слой. Слои read-only и кэшируются. Когда ты меняешь файл — инвалидируются **этот слой и все ниже него**. Поэтому правило:

> Меняющееся редко (зависимости) — ставь раньше.
> Меняющееся часто (код) — ставь позже.

Правильный порядок:

```dockerfile
COPY requirements.txt .
RUN pip install -r requirements.txt   # cache hit пока requirements.txt не меняется
COPY app/ .                            # инвалидируется на каждом изменении кода
```

Если поменять местами — `pip install` будет запускаться на каждое изменение исходника. Полминуты лишних на каждом build.

## Почему `--no-install-recommends`?

`apt-get install gcc` без флага тянет ~80 МБ рекомендуемых пакетов (documentation, manpages, suggested deps). С `--no-install-recommends` — только то, что в `Depends:`. Для рантайма этого хватает.

И обязательно `rm -rf /var/lib/apt/lists/*` **в той же `RUN`-инструкции** — иначе apt-кэш останется в слое.

## Multi-stage: что копируется и что нет

В финальный образ попадают **только** инструкции из последнего `FROM` (или того, что был последним `--target`'ом). Builder-стейдж — это рабочее пространство, оно остаётся в кэше builder'а, но не пакуется в результат.

Файлы из builder-стейджа явно копируются через `COPY --from=builder /path/in/builder /path/in/runtime`. Можно копировать и из произвольных образов: `COPY --from=alpine:latest /etc/passwd ...`.

## HEALTHCHECK exit codes

Docker интерпретирует exit code из CMD healthcheck:

- `0` — healthy
- `1` — unhealthy
- `2` — зарезервирован, не используй

Параметры:

- `--interval=30s` (default) — раз в N сек проверка
- `--timeout=30s` (default) — если CMD висит дольше — считается fail
- `--retries=3` (default) — сколько подряд fail'ов до статуса `unhealthy`
- `--start-period=0s` (default) — grace period после старта, fail'ы в нём НЕ считаются. Важно для медленно стартующих приложений (Java, миграции БД).

В k8s `HEALTHCHECK` из Docker НЕ используется — там свои `liveness/readiness/startup probes`. Но для compose, docker run и для GitHub Actions buildx `HEALTHCHECK` критичен.

## Почему `useradd --system`

`--system` — это юзер для сервисов, без интерактивного логина:
- UID берётся из системного диапазона (обычно 100-999), но мы переопределяем `--uid 1000`
- Пароль заблокирован (`!` в shadow)
- `--no-create-home` — не создаём `/home/app`
- `--shell /usr/sbin/nologin` — попытка интерактивного логина блокируется

Зачем UID именно 1000? Это первый «обычный» юзер на Linux. В Kubernetes PodSecurityStandards требует `runAsUser >= 1000`, чтобы не путаться с системными (которые часто имеют доступ к чувствительным сокетам).

## BuildKit cache mount — нюансы

```dockerfile
RUN --mount=type=cache,target=/root/.cache/pip \
    pip install -r requirements.txt
```

Что происходит:
- BuildKit создаёт persistent cache (на builder-машине), монтирует в `/root/.cache/pip` на время `RUN`
- Кэш живёт между сборками — pip пере-использует скачанные wheel'ы
- Кэш НЕ попадает в финальный слой — образ не растёт

Подводный камень: cache mount работает только в локальной buildx сборке. В CI на ephemeral runner'ах кэш пустой если не настроить `--cache-from` / `--cache-to` явно (например, в GitHub Actions через `type=gha`).

## Distroless как ультимативный финал

`gcr.io/distroless/python3-debian12` — образ Google'а:
- НЕТ shell (`/bin/sh` отсутствует)
- НЕТ package manager
- Только Python + glibc + сертификаты
- ~50 МБ

Минус: дебажить нельзя — `docker exec -it ... sh` не сработает. Только `--debug` тег с busybox или подключение через `kubectl debug --image=busybox`.

Используют в high-security / minimal-surface сетапах (финтех, банки, k8s namespaces с restricted PSS).

## Размер: куда уходят последние 100 МБ?

Финальный образ ~180 МБ распределён примерно так:
- python:3.13-slim base — ~150 МБ
- pandas + numpy — ~25 МБ (большие из-за бинарных C-расширений)
- fastapi, pydantic, uvicorn, starlette — ~5 МБ
- твой `main.py` — килобайты

Если нужно ещё меньше: убрать pandas (для нашего CSV хватит csv-модуля стандартной библиотеки) → ~80 МБ.
