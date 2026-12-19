#!/usr/bin/env bash
# Triển khai / rollback stack docker compose trên VM theo từng release (commit SHA).
#
# Cấu trúc thư mục trên VM (APP_DIR, mặc định /opt/devops-sample-app):
#   shared/.env              mật khẩu DB, HTTP_PORT (tạo tay 1 lần, không nằm trong git)
#   releases/<id>/           compose.yaml, docker/nginx/nginx.conf, release.env (BACKEND_IMAGE, FRONTEND_IMAGE)
#   current -> releases/<id> release đang chạy
#   history.log              <thời gian> <id> <deploy|rollback|auto-rollback> <ok|failed|rolledback>
#   backups/                 pg_dump trước mỗi lần chuyển release
#
# Cách dùng:
#   deploy.sh deploy <id>      kích hoạt release đã upload; lỗi thì tự quay về bản đang chạy
#   deploy.sh rollback [id]    quay về <id>, mặc định là bản chạy tốt gần nhất trước bản hiện tại
#   deploy.sh status           bản đang chạy, lịch sử gần đây, trạng thái container
#   deploy.sh list             các release còn trên máy
set -Eeuo pipefail

APP_DIR="${APP_DIR:-/opt/devops-sample-app}"
PROJECT="${COMPOSE_PROJECT:-devops-sample-app}"
WAIT_TIMEOUT="${WAIT_TIMEOUT:-180}"
KEEP_RELEASES="${KEEP_RELEASES:-10}"
KEEP_BACKUPS="${KEEP_BACKUPS:-10}"

RELEASES="$APP_DIR/releases"
HISTORY="$APP_DIR/history.log"
SHARED_ENV="$APP_DIR/shared/.env"

log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*" >&2; }
die() { log "LỖI: $*"; exit 1; }

current_id() {
  [ -L "$APP_DIR/current" ] || return 0
  basename "$(readlink "$APP_DIR/current")"
}

record() { printf '%s %s %s %s\n' "$(date -u '+%FT%TZ')" "$1" "$2" "$3" >> "$HISTORY"; }

compose() {
  local id="$1"; shift
  local dir="$RELEASES/$id"
  local args=(-p "$PROJECT" --project-directory "$dir" -f "$dir/compose.yaml")
  [ -f "$SHARED_ENV" ] && args+=(--env-file "$SHARED_ENV")
  args+=(--env-file "$dir/release.env")
  docker compose "${args[@]}" "$@"
}

http_port() {
  local port=""
  [ -f "$SHARED_ENV" ] && port=$(sed -n 's/^HTTP_PORT=//p' "$SHARED_ENV" | tail -n1)
  echo "${port:-8080}"
}

# Bản chạy tốt gần nhất, khác bản hiện tại, chưa từng bị rollback khỏi
previous_good() {
  [ -f "$HISTORY" ] || return 0
  local cur; cur=$(current_id)
  awk -v cur="$cur" '
    $4 == "ok"         { delete bad[$2]; good[++n] = $2 }
    $4 == "rolledback" { bad[$2] = 1 }
    END {
      for (i = n; i >= 1; i--)
        if (good[i] != cur && !(good[i] in bad)) { print good[i]; exit }
    }' "$HISTORY"
}

# 0 nếu release $1 được deploy lần đầu trước release $2 (tức là "lùi về bản cũ hơn")
older_than() {
  [ -f "$HISTORY" ] || return 1
  awk -v a="$1" -v b="$2" '
    $3 == "deploy" && !($2 in first) { first[$2] = NR }
    END { exit !((a in first) && (b in first) && first[a] < first[b]) }' "$HISTORY"
}

backup_db() {
  local cur="$1" label="$2"
  [ -n "$cur" ] || return 0
  local running
  running=$(compose "$cur" ps --status running --services 2>/dev/null || true)
  if ! grep -qx db <<< "$running"; then
    log "DB chưa chạy, bỏ qua backup"; return 0
  fi
  mkdir -p "$APP_DIR/backups"
  local file
  file="$APP_DIR/backups/$(date -u '+%Y%m%dT%H%M%SZ')-before-$label.sql.gz"
  log "Backup DB → $file"
  # $POSTGRES_* phải expand bên trong container db, không phải trên VM
  # shellcheck disable=SC2016
  compose "$cur" exec -T db sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB"' | gzip > "$file"
  # shellcheck disable=SC2012
  ls -1t "$APP_DIR"/backups/*.sql.gz 2>/dev/null | tail -n +"$((KEEP_BACKUPS + 1))" | xargs -r rm -f
}

smoke_test() {
  local port; port=$(http_port)
  local i health home
  for i in $(seq 1 20); do
    health=$(curl -fsS "http://127.0.0.1:$port/actuator/health" 2>/dev/null || true)
    home=$(curl -fsS "http://127.0.0.1:$port/" 2>/dev/null || true)
    if grep -q '"UP"' <<< "$health" && grep -q 'id="root"' <<< "$home"; then
      log "Smoke test OK (lần $i)"; return 0
    fi
    sleep 3
  done
  log "Smoke test thất bại"; return 1
}

# Chạy release <id>; trả về 0 nếu stack lên và smoke test qua
activate() {
  local id="$1"
  log "Kích hoạt release $id"
  # Image gắn tag theo SHA nên không đổi: chỉ pull khi máy chưa có
  compose "$id" up -d --pull missing --no-build --remove-orphans \
    --wait --wait-timeout "$WAIT_TIMEOUT" || { log "docker compose up thất bại"; return 1; }
  smoke_test || return 1
  ln -sfn "releases/$id" "$APP_DIR/current"
}

prune_releases() {
  local cur; cur=$(current_id)
  # shellcheck disable=SC2012
  ls -1t "$RELEASES" | tail -n +"$((KEEP_RELEASES + 1))" | while read -r old; do
    [ "$old" = "$cur" ] && continue
    log "Xoá release cũ $old"; rm -rf "${RELEASES:?}/$old"
  done
}

cmd_deploy() {
  local id="${1:?Thiếu release id}"
  [ -f "$RELEASES/$id/compose.yaml" ] || die "Không có release $id trong $RELEASES"
  local prev; prev=$(current_id)
  if [ "$prev" = "$id" ]; then log "Release $id đang chạy, triển khai lại"; fi

  backup_db "$prev" "$id"
  if activate "$id"; then
    record "$id" deploy ok
    log "Deploy $id thành công"
    prune_releases
    return 0
  fi

  record "$id" deploy failed
  compose "$id" logs --tail 50 >&2 || true
  if [ -n "$prev" ] && [ "$prev" != "$id" ]; then
    log "Tự rollback về $prev"
    if activate "$prev"; then
      record "$prev" auto-rollback ok
      die "Deploy $id lỗi, đã quay về $prev"
    fi
    record "$prev" auto-rollback failed
    die "Deploy $id lỗi và rollback về $prev cũng lỗi, cần xử lý tay"
  fi
  die "Deploy $id lỗi, không có bản trước để quay về"
}

# Cho phép gõ SHA ngắn: tìm release duy nhất bắt đầu bằng chuỗi đó
resolve_id() {
  local want="$1"
  if [ -d "$RELEASES/$want" ]; then echo "$want"; return 0; fi
  local matches
  matches=$(find "$RELEASES" -mindepth 1 -maxdepth 1 -type d -name "$want*" -printf '%f\n')
  [ "$(grep -c . <<< "$matches")" -eq 1 ] && { echo "$matches"; return 0; }
  echo "$want"
}

cmd_rollback() {
  local cur; cur=$(current_id)
  local target="${1:-}"
  if [ -n "$target" ]; then target=$(resolve_id "$target"); else target=$(previous_good); fi
  [ -n "$target" ] || die "Không tìm thấy bản nào để rollback (xem: deploy.sh status)"
  [ "$target" != "$cur" ] || die "$target đang chạy rồi"
  [ -f "$RELEASES/$target/compose.yaml" ] || die "Release $target không còn trên máy (đã bị xoá), hãy deploy lại commit đó"

  log "Rollback $cur → $target"
  backup_db "$cur" "rollback-$target"
  if activate "$target"; then
    # Chỉ đánh dấu bản hiện tại là "đã bị rollback" khi lùi về bản cũ hơn,
    # để lần rollback tiếp theo không quay lại đúng bản lỗi đó
    if [ -n "$cur" ] && older_than "$target" "$cur"; then record "$cur" rollback rolledback; fi
    record "$target" rollback ok
    log "Rollback về $target thành công"
    return 0
  fi
  record "$target" rollback failed
  if [ -n "$cur" ]; then
    log "Rollback lỗi, khởi động lại $cur"
    activate "$cur" || die "Không khôi phục được $cur, cần xử lý tay"
  fi
  die "Rollback về $target thất bại"
}

cmd_status() {
  local cur; cur=$(current_id)
  echo "Đang chạy: ${cur:-<chưa có>}"
  if [ -n "$cur" ]; then
    sed 's/^/  /' "$RELEASES/$cur/release.env"
  fi
  local prev; prev=$(previous_good)
  echo "Bản sẽ rollback về: ${prev:-<không có>}"
  echo "Lịch sử gần đây:"
  [ -f "$HISTORY" ] && tail -n 10 "$HISTORY" | sed 's/^/  /'
  if [ -n "$cur" ]; then compose "$cur" ps; fi
}

cmd_list() {
  local cur; cur=$(current_id)
  # shellcheck disable=SC2012
  ls -1t "$RELEASES" 2>/dev/null | while read -r r; do
    if [ "$r" = "$cur" ]; then echo "* $r"; else echo "  $r"; fi
  done
}

mkdir -p "$RELEASES"
case "${1:-}" in
  deploy)   shift; cmd_deploy "$@" ;;
  rollback) shift; cmd_rollback "$@" ;;
  status)   cmd_status ;;
  list)     cmd_list ;;
  *) sed -n '2,/^set -E/p' "$0" | sed '$d'; exit 2 ;;
esac
