#!/usr/bin/env bash
# Kiểm thử role app_deploy trên máy có Docker (CI hoặc máy dev), không cần VM thật: Ansible chạy local.
# Yêu cầu: ansible-core, image devops-sample-app/backend:local và frontend:local (docker compose build).
# Kịch bản: deploy A → deploy B → rollback (về A) → deploy bản lỗi C (tự quay về A) → rollback có chỉ định (về B)
#           → rollback về chính bản đang chạy bị từ chối.
set -Eeuo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ANSIBLE_DIR=$(dirname "$HERE")
ROOT=$(dirname "$ANSIBLE_DIR")
APP_DIR="${APP_DIR:-$(mktemp -d)}"
# Project compose riêng: không bao giờ đụng tới stack/volume thật nếu lỡ chạy trên VM
PROJECT=deploy-rollback-test
PORT="${HTTP_PORT:-18080}"
INVENTORY="$APP_DIR/inventory.yml"

step() { printf '\n==== %s ====\n' "$*"; }
fail() { echo "KIỂM THỬ THẤT BẠI: $*" >&2; exit 1; }
current() { basename "$(readlink "$APP_DIR/current")"; }
expect_current() { [ "$(current)" = "$1" ] || fail "mong đợi current=$1, thực tế=$(current)"; echo "OK current=$1"; }
backend_image() { docker inspect -f '{{.Config.Image}}' "$PROJECT-backend-1"; }

cleanup() { docker compose -p "$PROJECT" down -v --remove-orphans >/dev/null 2>&1 || true; }
trap cleanup EXIT
cleanup

mkdir -p "$APP_DIR/shared"
printf 'POSTGRES_DB=app\nPOSTGRES_USER=app\nPOSTGRES_PASSWORD=test-only\nHTTP_PORT=%s\n' "$PORT" > "$APP_DIR/shared/.env"
cat > "$INVENTORY" <<INV
app:
  hosts:
    localhost:
      ansible_connection: local
      ansible_python_interpreter: "$(command -v python3)"
INV

play() {
  ANSIBLE_CONFIG="$ANSIBLE_DIR/ansible.cfg" ansible-playbook -i "$INVENTORY" "$ANSIBLE_DIR/playbooks/deploy.yml" \
    -e "app_dir=$APP_DIR" -e "app_compose_project=$PROJECT" -e "app_src_dir=$ROOT" \
    -e app_wait_timeout=90 -e app_smoke_retries=10 "$@"
}
deploy() { play -e "app_release=$1" -e "app_backend_image=$2" -e "app_frontend_image=$3" -e "app_git_sha=$1"; }
rollback() { play -e app_deploy_action=rollback ${1:+-e "app_rollback_to=$1"}; }

docker tag devops-sample-app/backend:local  test/backend:a
docker tag devops-sample-app/frontend:local test/frontend:a
docker tag devops-sample-app/backend:local  test/backend:b
docker tag devops-sample-app/frontend:local test/frontend:b
# Bản lỗi: backend thoát ngay khi khởi động
printf 'FROM devops-sample-app/backend:local\nENTRYPOINT ["sh", "-c", "echo boom; exit 1"]\n' \
  | docker build -q -t test/backend:broken - >/dev/null

step "1. Deploy A (lần đầu)"
deploy rel-a test/backend:a test/frontend:a
expect_current rel-a
curl -fsS -X POST -H 'Content-Type: application/json' -d '{"content":"tu ban A"}' \
  "http://127.0.0.1:$PORT/api/notes" >/dev/null

step "2. Deploy B"
deploy rel-b test/backend:b test/frontend:b
expect_current rel-b
[ "$(backend_image)" = test/backend:b ] || fail "backend không chạy image B"

step "3. Rollback (không chỉ định) → về A"
rollback
expect_current rel-a
[ "$(backend_image)" = test/backend:a ] || fail "backend không chạy image A"
grep -q 'tu ban A' <<< "$(curl -fsS "http://127.0.0.1:$PORT/api/notes")" || fail "mất dữ liệu sau rollback"
echo "OK dữ liệu DB còn nguyên"

step "4. Deploy bản lỗi C → phải tự quay về A"
if deploy rel-c test/backend:broken test/frontend:b; then fail "deploy bản lỗi lại báo thành công"; fi
expect_current rel-a
grep -q '"UP"' <<< "$(curl -fsS "http://127.0.0.1:$PORT/actuator/health")" || fail "app không chạy sau auto-rollback"
echo "OK app vẫn UP"

step "5. Rollback có chỉ định → B"
rollback rel-b
expect_current rel-b

play -e app_deploy_action=status -e "app_status_file=$APP_DIR/status.md"
cat "$APP_DIR/status.md"
prev=$(sed -n 's/^Bản sẽ rollback về: //p' "$APP_DIR/status.md")
[ "$prev" = rel-a ] || fail "sau khi tiến lại B, bản rollback kế tiếp phải là A (thực tế: $prev)"
echo "OK bản rollback kế tiếp = rel-a"

step "6. Rollback về chính bản đang chạy phải bị từ chối"
if rollback rel-b; then fail "rollback về chính nó lại thành công"; fi

n_backups=$(find "$APP_DIR/backups" -name '*.sql.gz' | wc -l)
[ "$n_backups" -gt 0 ] || fail "không có file backup DB"
zcat "$(find "$APP_DIR/backups" -name '*.sql.gz' | head -1)" | grep -q 'CREATE TABLE' || fail "file backup rỗng"
echo "OK có $n_backups file backup DB"

echo
echo "TẤT CẢ KỊCH BẢN DEPLOY/ROLLBACK (ANSIBLE) ĐỀU ĐẠT"
