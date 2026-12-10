#!/usr/bin/env bash
# Kiểm tra /actuator/health; nếu lỗi thì gửi cảnh báo Slack và/hoặc Telegram.
# Cron ví dụ: */5 * * * * /opt/app/deploy/scripts/health-check.sh
set -euo pipefail

URL="${HEALTH_URL:-http://127.0.0.1:8080/actuator/health}"
HOST="$(hostname)"

notify() {
  local msg="$1"
  if [[ -n "${SLACK_WEBHOOK_URL:-}" ]]; then
    curl -fsS -X POST -H 'Content-Type: application/json' \
      --data "{\"text\":\"${msg}\"}" "$SLACK_WEBHOOK_URL" >/dev/null || true
  fi
  if [[ -n "${TELEGRAM_BOT_TOKEN:-}" && -n "${TELEGRAM_CHAT_ID:-}" ]]; then
    curl -fsS "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
      --data-urlencode "chat_id=${TELEGRAM_CHAT_ID}" \
      --data-urlencode "text=${msg}" >/dev/null || true
  fi
}

if body="$(curl -fsS --max-time 5 "$URL")" && grep -q '"status":"UP"' <<<"$body"; then
  echo "OK: $URL"
else
  notify "[ALERT] ${HOST}: app health check thất bại tại ${URL}"
  echo "FAIL: $URL" >&2
  exit 1
fi
