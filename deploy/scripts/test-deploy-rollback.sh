#!/usr/bin/env bash
# Kiểm thử deploy.sh trên máy có Docker (CI hoặc máy dev), không cần VM thật.
# Yêu cầu: đã có image devops-sample-app/backend:local và frontend:local (docker compose build).
# Kịch bản: deploy A → deploy B → rollback (về A) → deploy bản lỗi C (tự quay về A) → rollback có chỉ định (về B).
set -Eeuo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
DEPLOY="$ROOT/deploy/scripts/deploy.sh"
export APP_DIR="${APP_DIR:-$(mktemp -d)}"
export WAIT_TIMEOUT=90
# Project compose riêng: không bao giờ đụng tới stack/volume thật nếu lỡ chạy trên VM
export COMPOSE_PROJECT=deploy-rollback-test
PORT="${HTTP_PORT:-18080}"

step() { printf '\n==== %s ====\n' "$*"; }
fail() { echo "KIỂM THỬ THẤT BẠI: $*" >&2; exit 1; }
current() { basename "$(readlink "$APP_DIR/current")"; }
expect_current() { [ "$(current)" = "$1" ] || fail "mong đợi current=$1, thực tế=$(current)"; echo "OK current=$1"; }

cleanup() {
  docker compose -p "$COMPOSE_PROJECT" down -v --remove-orphans >/dev/null 2>&1 || true
}
trap cleanup EXIT
cleanup   # bắt đầu từ trạng thái sạch (xoá volume DB cũ của project cùng tên)

mkdir -p "$APP_DIR/shared"
printf 'POSTGRES_DB=app\nPOSTGRES_USER=app\nPOSTGRES_PASSWORD=test-only\nHTTP_PORT=%s\n' "$PORT" > "$APP_DIR/shared/.env"

# Tạo release giống như workflow upload lên VM
make_release() {
  local backend="$2" frontend="$3" dir="$APP_DIR/releases/$1"
  mkdir -p "$dir/docker/nginx"
  cp "$ROOT/compose.yaml" "$dir/"
  cp "$ROOT/docker/nginx/nginx.conf" "$dir/docker/nginx/"
  printf 'BACKEND_IMAGE=%s\nFRONTEND_IMAGE=%s\n' "$backend" "$frontend" > "$dir/release.env"
}

docker tag devops-sample-app/backend:local  test/backend:a
docker tag devops-sample-app/frontend:local test/frontend:a
docker tag devops-sample-app/backend:local  test/backend:b
docker tag devops-sample-app/frontend:local test/frontend:b
# Bản lỗi: backend thoát ngay khi khởi động
printf 'FROM devops-sample-app/backend:local\nENTRYPOINT ["sh", "-c", "echo boom; exit 1"]\n' \
  | docker build -q -t test/backend:broken - >/dev/null

make_release rel-a test/backend:a      test/frontend:a
make_release rel-b test/backend:b      test/frontend:b
make_release rel-c test/backend:broken test/frontend:b

step "1. Deploy A (lần đầu)"
"$DEPLOY" deploy rel-a
expect_current rel-a
curl -fsS -X POST -H 'Content-Type: application/json' -d '{"content":"tu ban A"}' \
  "http://127.0.0.1:$PORT/api/notes" >/dev/null

step "2. Deploy B"
"$DEPLOY" deploy rel-b
expect_current rel-b
[ "$(docker inspect -f '{{.Config.Image}}' "$COMPOSE_PROJECT-backend-1")" = test/backend:b ] || fail "backend không chạy image B"

step "3. Rollback (không chỉ định) → về A"
"$DEPLOY" rollback
expect_current rel-a
[ "$(docker inspect -f '{{.Config.Image}}' "$COMPOSE_PROJECT-backend-1")" = test/backend:a ] || fail "backend không chạy image A"
grep -q 'tu ban A' <<< "$(curl -fsS "http://127.0.0.1:$PORT/api/notes")" || fail "mất dữ liệu sau rollback"
echo "OK dữ liệu DB còn nguyên"

step "4. Deploy bản lỗi C → phải tự quay về A"
if "$DEPLOY" deploy rel-c; then fail "deploy bản lỗi lại báo thành công"; fi
expect_current rel-a
grep -q '"UP"' <<< "$(curl -fsS "http://127.0.0.1:$PORT/actuator/health")" || fail "app không chạy sau auto-rollback"
echo "OK app vẫn UP"

step "5. Rollback có chỉ định → B"
"$DEPLOY" rollback rel-b
expect_current rel-b

prev=$("$DEPLOY" status | sed -n 's/^Bản sẽ rollback về: //p')
[ "$prev" = rel-a ] || fail "sau khi tiến lại B, bản rollback kế tiếp phải là A (thực tế: $prev)"
echo "OK bản rollback kế tiếp = rel-a"

step "6. Rollback về chính bản đang chạy phải bị từ chối"
if "$DEPLOY" rollback rel-b; then fail "rollback về chính nó lại thành công"; fi

n_backups=$(find "$APP_DIR/backups" -name '*.sql.gz' | wc -l)
[ "$n_backups" -gt 0 ] || fail "không có file backup DB"
echo "OK có $n_backups file backup DB"

step "Trạng thái cuối"
"$DEPLOY" status
echo
echo "TẤT CẢ KỊCH BẢN DEPLOY/ROLLBACK ĐỀU ĐẠT"
