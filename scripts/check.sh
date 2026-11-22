#!/usr/bin/env bash
# Автоматическая проверка ДЗ (уровень 10).
# Нужны только Docker с Compose и curl. Запуск: ./scripts/check.sh
#
# Переменные (необязательно):
#   N            сколько раз вызвать POST /increment (по умолчанию 5)
#   BACKUP_FILE  куда сохранить резервную копию (по умолчанию ./backups/redis-data-<время>.tar)
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="hw3check-$$-$(date +%s)"        # уникальный проект: ничего не пересекается с вашим
N="${N:-5}"
BACKUP_FILE="${BACKUP_FILE:-$ROOT/backups/redis-data-$(date +%Y%m%d-%H%M%S).tar}"

STAGE="инициализация"
PROJECT_UP=0

# ---------- вспомогательное ----------
TIMEOUT_BIN="$(command -v timeout || command -v gtimeout || true)"
# t <секунды> команда... : выполнить с тайм-аутом (если утилита timeout есть)
t() {
  local secs=$1; shift
  if [ -n "$TIMEOUT_BIN" ]; then "$TIMEOUT_BIN" "$secs" "$@"; else "$@"; fi
}

dc() { docker compose -p "$PROJECT" --project-directory "$ROOT" -f "$ROOT/compose.yaml" "$@"; }

stage() { STAGE="$*"; echo; echo "==> $STAGE"; }
fail()  { echo "ОШИБКА: $*" >&2; exit 1; }
ok()    { echo "    ok: $*"; }

expect_eq() { # описание, получено, ожидалось
  [ "$2" = "$3" ] || fail "$1: ожидалось '$3', получено '$2'"
  ok "$1 = $3"
}

http_code() { curl -s -o /dev/null -w '%{http_code}' --connect-timeout 2 --max-time 5 "$@" || true; }
json_count() { sed -n 's/.*"count": *\([0-9][0-9]*\).*/\1/p'; }
get_count()  { curl -fsS --connect-timeout 2 --max-time 5 "$URL/" | json_count; }
post_count() { curl -fsS --connect-timeout 2 --max-time 5 -X POST "$URL/increment" | json_count; }

# wait_code <код> <путь> <секунды>: ждать нужный HTTP-код, иначе ошибка по тайм-ауту
wait_code() {
  local want=$1 path=$2 limit=$3 got deadline=$((SECONDS + $3))
  while :; do
    got="$(http_code "$URL$path")"
    [ "$got" = "$want" ] && { ok "GET $path -> $want"; return 0; }
    [ "$SECONDS" -ge "$deadline" ] && fail "GET $path: ждали $want, последний ответ $got (тайм-аут ${limit}с)"
    sleep 1
  done
}

pick_port() { # свободный порт на 127.0.0.1
  local p i
  for i in $(seq 1 50); do
    p=$((20000 + RANDOM % 20000))
    if ! (exec 3<>"/dev/tcp/127.0.0.1/$p") 2>/dev/null; then echo "$p"; return 0; fi
  done
  return 1
}

cleanup() {
  local rc=$?
  trap - EXIT
  if [ "$rc" -ne 0 ] && [ "$PROJECT_UP" = 1 ]; then
    echo "--- последние логи сервисов ---" >&2
    dc logs --no-color --tail 20 >&2 2>&1 || true
  fi
  if [ "$PROJECT_UP" = 1 ]; then
    echo "[cleanup] удаляю тестовый проект $PROJECT (с volumes)" >&2
    dc down -v --remove-orphans >/dev/null 2>&1 || true
  fi
  if [ "$rc" -ne 0 ]; then
    echo "ПРОВЕРКА НЕ ПРОЙДЕНА на этапе: $STAGE (код $rc)" >&2
  fi
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# ---------- проверка окружения ----------
stage "окружение: docker, compose, curl"
command -v docker >/dev/null || fail "docker не найден"
docker compose version >/dev/null 2>&1 || fail "docker compose не найден"
command -v curl >/dev/null || fail "curl не найден"
docker info >/dev/null 2>&1 || fail "демон Docker недоступен"

APP_PORT="$(pick_port)" || fail "не нашёл свободный порт"
GREETING="check-greeting"
export APP_PORT GREETING                 # переменные окружения важнее файла .env
URL="http://127.0.0.1:$APP_PORT"
echo "    проект: $PROJECT, порт: $APP_PORT"

# ---------- 1. запуск с пустым хранилищем ----------
stage "1. создание тестового проекта с пустым хранилищем"
PROJECT_UP=1
t 600 docker compose -p "$PROJECT" --project-directory "$ROOT" -f "$ROOT/compose.yaml" \
  up -d --build --wait --wait-timeout 120
wait_code 200 /readyz 60

stage "1a. ограничения контейнера app"
APP_CID="$(dc ps -q app)"
expect_eq "UID процесса" "$([ "$(dc exec -T app id -u)" != 0 ] && echo nonzero || echo zero)" nonzero
expect_eq "rootfs только для чтения" "$(docker inspect -f '{{.HostConfig.ReadonlyRootfs}}' "$APP_CID")" true
expect_eq "лимит памяти (байт)" "$(docker inspect -f '{{.HostConfig.Memory}}' "$APP_CID")" 268435456
expect_eq "лимит CPU (1e-9 ядра)" "$(docker inspect -f '{{.HostConfig.NanoCpus}}' "$APP_CID")" 1000000000
if dc exec -T app sh -c 'touch /rootfs-write-test' 2>/dev/null; then
  fail "запись в корневую ФС app удалась"
fi
ok "запись в корневую ФС запрещена"

# ---------- 2. счётчик ----------
stage "2. счётчик: исходный 0, затем $N инкрементов"
expect_eq "исходный count" "$(get_count)" 0
for i in $(seq 1 "$N"); do
  expect_eq "POST #$i" "$(post_count)" "$i"
done
expect_eq "GET / после $N POST" "$(get_count)" "$N"

# ---------- 3. пересоздание app ----------
stage "3. пересоздание только контейнера app"
OLD_CID="$APP_CID"
t 300 docker compose -p "$PROJECT" --project-directory "$ROOT" -f "$ROOT/compose.yaml" \
  up -d --wait --wait-timeout 60 --no-deps --force-recreate app
APP_CID="$(dc ps -q app)"
[ "$APP_CID" != "$OLD_CID" ] || fail "контейнер app не был пересоздан"
ok "контейнер app новый"
wait_code 200 /readyz 60
expect_eq "count после пересоздания app" "$(get_count)" "$N"

# ---------- 4. отключение и возврат Redis ----------
stage "4. остановка Redis: app жив, но не готов"
t 120 docker compose -p "$PROJECT" --project-directory "$ROOT" -f "$ROOT/compose.yaml" stop redis
expect_eq "GET /healthz" "$(http_code "$URL/healthz")" 200
wait_code 503 /readyz 30
expect_eq "GET /" "$(http_code "$URL/")" 503
expect_eq "POST /increment" "$(http_code -X POST "$URL/increment")" 503

stage "4a. запуск Redis: app восстанавливается без перезапуска"
t 120 docker compose -p "$PROJECT" --project-directory "$ROOT" -f "$ROOT/compose.yaml" start redis
wait_code 200 /readyz 60
[ "$(dc ps -q app)" = "$APP_CID" ] || fail "контейнер app был перезапущен"
ok "контейнер app тот же"
expect_eq "count после возврата Redis" "$(get_count)" "$N"
expect_eq "следующий POST" "$(post_count)" "$((N + 1))"
N=$((N + 1))

# ---------- 5. резервная копия ----------
stage "5. согласованная резервная копия каталога данных Redis"
mkdir -p "$(dirname "$BACKUP_FILE")"
BACKUP_DIR="$(cd "$(dirname "$BACKUP_FILE")" && pwd)"
BACKUP_NAME="$(basename "$BACKUP_FILE")"
t 120 docker compose -p "$PROJECT" --project-directory "$ROOT" -f "$ROOT/compose.yaml" stop app redis
# Берём тома остановленного контейнера redis (--volumes-from, как в документации Docker);
# tar сохраняет структуру и права (-p). Образ берём тот же, что у redis.
REDIS_CID="$(dc ps -aq redis)"
[ -n "$REDIS_CID" ] || fail "не нашёл контейнер redis"
REDIS_IMAGE="$(docker inspect -f '{{.Image}}' "$REDIS_CID")"
t 120 docker run --rm --volumes-from "$REDIS_CID:ro" -v "$BACKUP_DIR:/backup" \
  --entrypoint tar "$REDIS_IMAGE" -cpf "/backup/$BACKUP_NAME" -C /data .
[ -s "$BACKUP_DIR/$BACKUP_NAME" ] || fail "файл резервной копии пуст или не создан"
LISTING="$(t 120 docker run --rm -v "$BACKUP_DIR:/backup:ro" \
  --entrypoint tar "$REDIS_IMAGE" -tf "/backup/$BACKUP_NAME")"
grep -q 'appendonlydir' <<<"$LISTING" || fail "в архиве нет каталога appendonlydir"
ok "резервная копия: $BACKUP_DIR/$BACKUP_NAME ($(wc -c <"$BACKUP_DIR/$BACKUP_NAME") байт)"

# ---------- 6. удаление ----------
stage "6. удаление тестового проекта вместе с volumes"
dc down -v --remove-orphans
PROJECT_UP=0
LEFT="$(docker ps -aq --filter "label=com.docker.compose.project=$PROJECT"; \
        docker volume ls -q --filter "label=com.docker.compose.project=$PROJECT")"
[ -z "$LEFT" ] || fail "после down -v остались ресурсы проекта: $LEFT"
ok "контейнеров и volumes проекта не осталось"

STAGE="готово"
echo
echo "ВСЕ ЭТАПЫ ПРОЙДЕНЫ"
