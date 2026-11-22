# ДЗ по Docker: приложение со счётчиком

Код приложения (`app/`) не изменён. Образ: `python:3.13-slim`, хранилище: `redis:7.4-alpine`.

## Файлы

| Файл | Зачем |
| --- | --- |
| `Dockerfile`, `.dockerignore` | образ приложения (процесс запускается от UID 10001) |
| `compose.sqlite.yaml` | уровень 6: app + SQLite в именованном volume |
| `compose.yaml` | уровни 8 и 10: app + Redis, healthcheck, ограничения |
| `.env.example` | настраиваемые порт и приветствие |
| `scripts/check.sh` | автоматическая проверка (уровень 10) |

## Настройки Compose

Скопируйте `cp .env.example .env` и поправьте значения (без `.env` действуют значения по умолчанию).

| Переменная | По умолчанию | Смысл |
| --- | --- | --- |
| `APP_PORT` | `8080` | порт на компьютере; внутри контейнера всегда `8000` |
| `GREETING` | `Hello, Docker!` | поле `greeting` в ответе |

В `compose.yaml` наружу публикуется только порт `app`; у `redis` нет `ports`.

## Уровень 4: один контейнер

```sh
docker build -t counter-app .
docker run -d --name counter -p 8080:8000 -e GREETING="Привет, ВШЭ!" counter-app
curl -fsS http://127.0.0.1:8080/
curl -fsS -X POST http://127.0.0.1:8080/increment
docker logs counter
docker rm -f counter
```

## Уровень 6: Compose и volume

```sh
docker compose -f compose.sqlite.yaml up -d --build
curl -fsS -X POST http://127.0.0.1:8080/increment      # несколько раз
docker compose -f compose.sqlite.yaml down              # БЕЗ -v: volume остаётся
docker compose -f compose.sqlite.yaml up -d
curl -fsS http://127.0.0.1:8080/                        # count сохранился
docker compose -f compose.sqlite.yaml down -v           # убрать за собой
```

## Уровень 8: app + Redis

```sh
docker compose up -d --build --wait
docker compose ps                                       # оба сервиса healthy
for i in 1 2 3; do curl -fsS -X POST http://127.0.0.1:8080/increment; done   # запомнить N

docker compose down && docker compose up -d --wait      # без -v
curl -fsS http://127.0.0.1:8080/                        # тот же N

docker compose stop redis
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/healthz              # 200
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/readyz               # 503
curl -s -o /dev/null -w '%{http_code}\n' -X POST http://127.0.0.1:8080/increment    # 503

docker compose start redis                              # подождать healthy
curl -fsS http://127.0.0.1:8080/                        # снова N, app не перезапускали
curl -fsS -X POST http://127.0.0.1:8080/increment       # N + 1
```

Healthcheck `app` обращается к `/readyz`: контейнер «healthy», когда доступен Redis,
поэтому при остановленном Redis `app` показывается `unhealthy`, но продолжает работать.
Redis запущен с `--appendonly yes`, журнал лежит в volume `redis-data` (`/data`).

## Уровень 10: ограничения и автопроверка

В `compose.yaml` у `app`: `user: 10001:10001`, `read_only: true`, `cap_drop: [ALL]`,
`no-new-privileges`, `mem_limit: 256m`, `cpus: 1.0`.

```sh
./scripts/check.sh
```

Нужны только Docker с Compose и curl. Скрипт создаёт проект `hw3check-<pid>-<время>` на свободном порту, проходит
все шесть этапов (плюс проверку ограничений контейнера), при ошибке пишет этап и возвращает
ненулевой код. Через `trap` он удаляет только свой проект (`down -v` по его имени).
Резервная копия сохраняется в `backups/redis-data-<время>.tar` (путь можно задать через `BACKUP_FILE`);
это результат работы, поэтому файл не удаляется.

## Отчёт о проверках

Вставьте сюда вывод своих запусков:

- Уровень 4: один контейнер


Команды:

```sh
docker build -t counter-app .
docker run -d --name counter -p 8080:8000 -e GREETING="Привет, ВШЭ!" counter-app
curl -fsS http://127.0.0.1:8080/
curl -fsS -X POST http://127.0.0.1:8080/increment
docker logs counter
```

Вывод curl:

```
$ curl -fsS http://127.0.0.1:8080/
{"greeting": "Привет, ВШЭ!", "count": 0, "hostname": "c64c26847f92", "storage": "sqlite"}

$ curl -fsS -X POST http://127.0.0.1:8080/increment
{"greeting": "Привет, ВШЭ!", "count": 1, "hostname": "c64c26847f92", "storage": "sqlite"}

$ curl -fsS -X POST http://127.0.0.1:8080/increment
{"greeting": "Привет, ВШЭ!", "count": 2, "hostname": "c64c26847f92", "storage": "sqlite"}

$ curl -fsS http://127.0.0.1:8080/
{"greeting": "Привет, ВШЭ!", "count": 2, "hostname": "c64c26847f92", "storage": "sqlite"}
```

Логи (`docker logs counter`):

```
2026-11-22 18:12:21,323 listening port=8000 storage=sqlite
2026-11-22 18:13:00,589 http 172.17.0.1 "GET / HTTP/1.1" 200 -
2026-11-22 18:13:14,430 http 172.17.0.1 "POST /increment HTTP/1.1" 200 -
2026-11-22 18:13:55,431 http 172.17.0.1 "POST /increment HTTP/1.1" 200 -
2026-11-22 18:14:13,563 http 172.17.0.1 "GET / HTTP/1.1" 200 -
```


- Уровень 6: Comepose и данные

```sh
docker compose -f compose.sqlite.yaml up -d --build
curl -fsS -X POST http://127.0.0.1:8080/increment   
```

```
{"greeting": "Привет из Docker!", "count": 3, "hostname": "0e818ed49ac2", "storage": "sqlite"}
```

Удаляем и заново создаём контейнер (без `-v`):

```sh
docker compose -f compose.sqlite.yaml down
docker compose -f compose.sqlite.yaml up -d
curl -fsS http://127.0.0.1:8080/
```

```
[+] Running 2/2
 ✔ Container hw3-app-1  Removed
 ✔ Network hw3_default  Removed
[+] Running 2/2
 ✔ Network hw3_default  Created
 ✔ Container hw3-app-1  Started
{"greeting": "Привет из Docker!", "count": 3, "hostname": "5e90f12b4c37", "storage": "sqlite"}
```
- Уровень 8:  app + Redis
```sh
docker compose up -d --build --wait
compose ps
```

```
NAME          IMAGE              COMMAND                  SERVICE   CREATED          STATUS                    PORTS
hw3-app-1     hw3-app            "python app.py"          app       56 seconds ago   Up 49 seconds (healthy)   0.0.0.0:8080->8000/tcp, [::]:8080->8000/tcp
hw3-redis-1   redis:7.4-alpine   "docker-entrypoint.s…"   redis     56 seconds ago   Up 55 seconds (healthy)   6379/tcp

```

```sh
docker compose down
docker compose up -d --wait
curl -fsS http://127.0.0.1:8080/
```

```
{"greeting": "Привет из Docker!", "count": 3, "hostname": "6fde762f1e57", "storage": "redis"}   
{"greeting": "Привет из Docker!", "count": 3, "hostname": "ccf0976243f0", "storage": "redis"}   
```

```sh
docker compose stop redis
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/healthz
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/readyz
curl -s -o /dev/null -w '%{http_code}\n' -X POST http://127.0.0.1:8080/increment
```

```
200
503
503
```

```sh
docker compose start redis
curl -fsS http://127.0.0.1:8080/
curl -fsS -X POST http://127.0.0.1:8080/increment
```

```
{"greeting": "Привет из Docker!", "count": 3, "hostname": "ccf0976243f0", "storage": "redis"}
{"greeting": "Привет из Docker!", "count": 4, "hostname": "ccf0976243f0", "storage": "redis"}
```
- Уровень 10: вывод **двух** успешных запусков `./scripts/check.sh` подряд

## Уровень 10: автоматическая проверка

Команда: `./scripts/check.sh`. Два успешных запуска подряд.

### Запуск 1
```

==> окружение: docker, compose, curl
    проект: hw3check-38274-1795378801, порт: 24517

==> 1. создание тестового проекта с пустым хранилищем
time="2026-11-22T23:20:01+03:00" level=warning msg="Docker Compose is configured to build using Bake, but buildx isn't installed"
#0 building with "default" instance using docker driver

#1 [app internal] load build definition from Dockerfile
#1 transferring dockerfile: 909B done
#1 DONE 0.0s

#2 [app internal] load metadata for docker.io/library/python:3.13-slim
#2 DONE 0.0s

#3 [app internal] load .dockerignore
#3 transferring context: 174B done
#3 DONE 0.0s

#4 [app internal] load build context
#4 DONE 0.0s

#5 [app 1/6] FROM docker.io/library/python:3.13-slim@sha256:e48f59cdba69a3cbd9ed2cf0f348d90d45a8d350d98134cf1070bc106ee9ed90
#5 resolve docker.io/library/python:3.13-slim@sha256:e48f59cdba69a3cbd9ed2cf0f348d90d45a8d350d98134cf1070bc106ee9ed90 0.0s done
#5 DONE 0.0s

#4 [app internal] load build context
#4 transferring context: 94B done
#4 DONE 0.0s

#6 [app 3/6] COPY app/requirements.txt ./
#6 CACHED

#7 [app 5/6] COPY app/app.py ./
#7 CACHED

#8 [app 2/6] WORKDIR /srv/app
#8 CACHED

#9 [app 4/6] RUN pip install -r requirements.txt
#9 CACHED

#10 [app 6/6] RUN useradd --system --uid 10001 --no-create-home --shell /usr/sbin/nologin app     && mkdir /data     && chown 10001:10001 /data
#10 CACHED

#11 [app] exporting to image
#11 exporting layers done
#11 exporting manifest sha256:28342c88173f2ff0416f98e9b7489f6b846cf9eb6db21b7daeff16643e0a1183 0.0s done
#11 exporting config sha256:61854c85968c8d4f52b3b5346f369af8bbd2043b3efa73a6c1972ee723c61e1d 0.0s done
#11 exporting attestation manifest sha256:24e005c2bf28284d35414324517a12fc30c3c2d0dda13672a8452a32cc5d4f61 0.0s done
#11 exporting manifest list sha256:b436af370a0a01ff8c6f52c96dae6de304296acd4776f79093a0ceed8d861d4e
#11 exporting manifest list sha256:b436af370a0a01ff8c6f52c96dae6de304296acd4776f79093a0ceed8d861d4e 0.0s done
#11 naming to docker.io/library/hw3check-38274-1795378801-app:latest done
#11 unpacking to docker.io/library/hw3check-38274-1795378801-app:latest 0.0s done
#11 DONE 0.2s

#12 [app] resolving provenance for metadata file
#12 DONE 0.0s
 app  Built
 Network hw3check-38274-1795378801_default  Creating
 Network hw3check-38274-1795378801_default  Created
 Volume hw3check-38274-1795378801_redis-data  Creating
 Volume hw3check-38274-1795378801_redis-data  Created
 Container hw3check-38274-1795378801-redis-1  Creating
 Container hw3check-38274-1795378801-redis-1  Created
 Container hw3check-38274-1795378801-app-1  Creating
 Container hw3check-38274-1795378801-app-1  Created
 Container hw3check-38274-1795378801-redis-1  Starting
 Container hw3check-38274-1795378801-redis-1  Started
 Container hw3check-38274-1795378801-redis-1  Waiting
 Container hw3check-38274-1795378801-redis-1  Healthy
 Container hw3check-38274-1795378801-app-1  Starting
 Container hw3check-38274-1795378801-app-1  Started
 Container hw3check-38274-1795378801-redis-1  Waiting
 Container hw3check-38274-1795378801-app-1  Waiting
 Container hw3check-38274-1795378801-redis-1  Healthy
 Container hw3check-38274-1795378801-app-1  Healthy
    ok: GET /readyz -> 200

==> 1a. ограничения контейнера app
    ok: UID процесса = nonzero
    ok: rootfs только для чтения = true
    ok: лимит памяти (байт) = 268435456
    ok: лимит CPU (1e-9 ядра) = 1000000000
    ok: запись в корневую ФС запрещена

==> 2. счётчик: исходный 0, затем 5 инкрементов
    ok: исходный count = 0
    ok: POST #1 = 1
    ok: POST #2 = 2
    ok: POST #3 = 3
    ok: POST #4 = 4
    ok: POST #5 = 5
    ok: GET / после 5 POST = 5

==> 3. пересоздание только контейнера app
 Container hw3check-38274-1795378801-app-1  Recreate
 Container hw3check-38274-1795378801-app-1  Recreated
 Container hw3check-38274-1795378801-app-1  Starting
 Container hw3check-38274-1795378801-app-1  Started
 Container hw3check-38274-1795378801-app-1  Waiting
 Container hw3check-38274-1795378801-app-1  Healthy
    ok: контейнер app новый
    ok: GET /readyz -> 200
    ok: count после пересоздания app = 5

==> 4. остановка Redis: app жив, но не готов
 Container hw3check-38274-1795378801-redis-1  Stopping
 Container hw3check-38274-1795378801-redis-1  Stopped
    ok: GET /healthz = 200
    ok: GET /readyz -> 503
    ok: GET / = 503
    ok: POST /increment = 503

==> 4a. запуск Redis: app восстанавливается без перезапуска
 Container hw3check-38274-1795378801-redis-1  Starting
 Container hw3check-38274-1795378801-redis-1  Started
    ok: GET /readyz -> 200
    ok: контейнер app тот же
    ok: count после возврата Redis = 5
    ok: следующий POST = 6

==> 5. согласованная резервная копия каталога данных Redis
 Container hw3check-38274-1795378801-app-1  Stopping
 Container hw3check-38274-1795378801-app-1  Stopped
 Container hw3check-38274-1795378801-redis-1  Stopping
 Container hw3check-38274-1795378801-redis-1  Stopped
    ok: резервная копия: /home/minhduc/hw3/backups/redis-data-20261122-232001.tar (6144 байт)

==> 6. удаление тестового проекта вместе с volumes
 Container hw3check-38274-1795378801-app-1  Stopping
 Container hw3check-38274-1795378801-app-1  Stopped
 Container hw3check-38274-1795378801-app-1  Removing
 Container hw3check-38274-1795378801-app-1  Removed
 Container hw3check-38274-1795378801-redis-1  Stopping
 Container hw3check-38274-1795378801-redis-1  Stopped
 Container hw3check-38274-1795378801-redis-1  Removing
 Container hw3check-38274-1795378801-redis-1  Removed
 Volume hw3check-38274-1795378801_redis-data  Removing
 Network hw3check-38274-1795378801_default  Removing
 Volume hw3check-38274-1795378801_redis-data  Removed
 Network hw3check-38274-1795378801_default  Removed
    ok: контейнеров и volumes проекта не осталось

ВСЕ ЭТАПЫ ПРОЙДЕНЫ
```

### Запуск 2
```

==> окружение: docker, compose, curl
    проект: hw3check-40579-1795379046, порт: 23451

==> 1. создание тестового проекта с пустым хранилищем
time="2026-11-22T23:24:06+03:00" level=warning msg="Docker Compose is configured to build using Bake, but buildx isn't installed"
#0 building with "default" instance using docker driver

#1 [app internal] load build definition from Dockerfile
#1 transferring dockerfile: 909B done
#1 DONE 0.0s

#2 [app internal] load metadata for docker.io/library/python:3.13-slim
#2 DONE 0.0s

#3 [app internal] load .dockerignore
#3 transferring context: 174B done
#3 DONE 0.0s

#4 [app internal] load build context
#4 DONE 0.0s

#5 [app 1/6] FROM docker.io/library/python:3.13-slim@sha256:e48f59cdba69a3cbd9ed2cf0f348d90d45a8d350d98134cf1070bc106ee9ed90
#5 resolve docker.io/library/python:3.13-slim@sha256:e48f59cdba69a3cbd9ed2cf0f348d90d45a8d350d98134cf1070bc106ee9ed90 0.0s done
#5 DONE 0.0s

#4 [app internal] load build context
#4 transferring context: 94B done
#4 DONE 0.0s

#6 [app 5/6] COPY app/app.py ./
#6 CACHED

#7 [app 2/6] WORKDIR /srv/app
#7 CACHED

#8 [app 3/6] COPY app/requirements.txt ./
#8 CACHED

#9 [app 4/6] RUN pip install -r requirements.txt
#9 CACHED

#10 [app 6/6] RUN useradd --system --uid 10001 --no-create-home --shell /usr/sbin/nologin app     && mkdir /data     && chown 10001:10001 /data
#10 CACHED

#11 [app] exporting to image
#11 exporting layers done
#11 exporting manifest sha256:acd5fef4a3ea78b5dc415c8f6fc3563a10cc92f969da44bc3b4c60fe02a9c1e4 0.0s done
#11 exporting config sha256:81ccb3c93a877ea0568f1015a815ba2d7b77c7ddaecbf6b75a77992be603bc0a 0.0s done
#11 exporting attestation manifest sha256:02a5abe7c5c37e4c99bd32ccf1bde4bbfdd8ae1cc5b30da29b317b6b8c282ce7
#11 exporting attestation manifest sha256:02a5abe7c5c37e4c99bd32ccf1bde4bbfdd8ae1cc5b30da29b317b6b8c282ce7 0.0s done
#11 exporting manifest list sha256:bf041aef07d44f4256a076fa344d214f6cf6ea1b0d970d66c44f3a94ef059489 0.0s done
#11 naming to docker.io/library/hw3check-40579-1795379046-app:latest done
#11 unpacking to docker.io/library/hw3check-40579-1795379046-app:latest 0.0s done
#11 DONE 0.2s

#12 [app] resolving provenance for metadata file
#12 DONE 0.0s
 app  Built
 Network hw3check-40579-1795379046_default  Creating
 Network hw3check-40579-1795379046_default  Created
 Volume hw3check-40579-1795379046_redis-data  Creating
 Volume hw3check-40579-1795379046_redis-data  Created
 Container hw3check-40579-1795379046-redis-1  Creating
 Container hw3check-40579-1795379046-redis-1  Created
 Container hw3check-40579-1795379046-app-1  Creating
 Container hw3check-40579-1795379046-app-1  Created
 Container hw3check-40579-1795379046-redis-1  Starting
 Container hw3check-40579-1795379046-redis-1  Started
 Container hw3check-40579-1795379046-redis-1  Waiting
 Container hw3check-40579-1795379046-redis-1  Healthy
 Container hw3check-40579-1795379046-app-1  Starting
 Container hw3check-40579-1795379046-app-1  Started
 Container hw3check-40579-1795379046-redis-1  Waiting
 Container hw3check-40579-1795379046-app-1  Waiting
 Container hw3check-40579-1795379046-redis-1  Healthy
 Container hw3check-40579-1795379046-app-1  Healthy
    ok: GET /readyz -> 200

==> 1a. ограничения контейнера app
    ok: UID процесса = nonzero
    ok: rootfs только для чтения = true
    ok: лимит памяти (байт) = 268435456
    ok: лимит CPU (1e-9 ядра) = 1000000000
    ok: запись в корневую ФС запрещена

==> 2. счётчик: исходный 0, затем 5 инкрементов
    ok: исходный count = 0
    ok: POST #1 = 1
    ok: POST #2 = 2
    ok: POST #3 = 3
    ok: POST #4 = 4
    ok: POST #5 = 5
    ok: GET / после 5 POST = 5

==> 3. пересоздание только контейнера app
 Container hw3check-40579-1795379046-app-1  Recreate
 Container hw3check-40579-1795379046-app-1  Recreated
 Container hw3check-40579-1795379046-app-1  Starting
 Container hw3check-40579-1795379046-app-1  Started
 Container hw3check-40579-1795379046-app-1  Waiting
 Container hw3check-40579-1795379046-app-1  Healthy
    ok: контейнер app новый
    ok: GET /readyz -> 200
    ok: count после пересоздания app = 5

==> 4. остановка Redis: app жив, но не готов
 Container hw3check-40579-1795379046-redis-1  Stopping
 Container hw3check-40579-1795379046-redis-1  Stopped
    ok: GET /healthz = 200
    ok: GET /readyz -> 503
    ok: GET / = 503
    ok: POST /increment = 503

==> 4a. запуск Redis: app восстанавливается без перезапуска
 Container hw3check-40579-1795379046-redis-1  Starting
 Container hw3check-40579-1795379046-redis-1  Started
    ok: GET /readyz -> 200
    ok: контейнер app тот же
    ok: count после возврата Redis = 5
    ok: следующий POST = 6

==> 5. согласованная резервная копия каталога данных Redis
 Container hw3check-40579-1795379046-app-1  Stopping
 Container hw3check-40579-1795379046-app-1  Stopped
 Container hw3check-40579-1795379046-redis-1  Stopping
 Container hw3check-40579-1795379046-redis-1  Stopped
    ok: резервная копия: /home/minhduc/hw3/backups/redis-data-20261122-232406.tar (6144 байт)

==> 6. удаление тестового проекта вместе с volumes
 Container hw3check-40579-1795379046-app-1  Stopping
 Container hw3check-40579-1795379046-app-1  Stopped
 Container hw3check-40579-1795379046-app-1  Removing
 Container hw3check-40579-1795379046-app-1  Removed
 Container hw3check-40579-1795379046-redis-1  Stopping
 Container hw3check-40579-1795379046-redis-1  Stopped
 Container hw3check-40579-1795379046-redis-1  Removing
 Container hw3check-40579-1795379046-redis-1  Removed
 Volume hw3check-40579-1795379046_redis-data  Removing
 Network hw3check-40579-1795379046_default  Removing
 Volume hw3check-40579-1795379046_redis-data  Removed
 Network hw3check-40579-1795379046_default  Removed
    ok: контейнеров и volumes проекта не осталось

ВСЕ ЭТАПЫ ПРОЙДЕНЫ
```
