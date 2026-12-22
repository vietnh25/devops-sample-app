#!/usr/bin/env bash
# Kiểm tra stack trên kind qua Ingress (cổng host 8081): frontend, API, ghi/đọc DB,
# không lộ actuator, header bảo mật, HPA có số liệu, NetworkPolicy.
set -euo pipefail
BASE="${BASE_URL:-http://localhost:8081}"
NAMESPACE=devops-sample-app
RELEASE=devops-sample-app
fail() { echo "LỖI: $*" >&2; exit 1; }

# Traefik bỏ qua route /api khi backend chưa có endpoint, lúc đó /api rơi về frontend (trả trang React).
# Pod vừa Ready thì Traefik cần thêm chút thời gian để cập nhật route.
for _ in $(seq 1 30); do
  hello=$(curl -fsS "$BASE/api/hello" 2>/dev/null || true)
  [[ -n "$hello" && "$hello" != *'<div id="root">'* ]] && break
  hello=""
  sleep 1
done
[[ -n "$hello" ]] || fail "Ingress chưa chuyển /api tới backend sau 30 giây"

grep -q '<div id="root">' <<<"$(curl -fsS "$BASE/")" || fail "trang chủ không phải app React"
echo "$hello"
note="k8s smoke $(date +%s)"
curl -fsS -X POST -H 'Content-Type: application/json' -d "{\"content\":\"$note\"}" "$BASE/api/notes"; echo
grep -q "$note" <<<"$(curl -fsS "$BASE/api/notes")" || fail "không đọc lại được note vừa ghi"
curl -fsS "$BASE/actuator/health"; echo

# Chỉ /actuator/health đi vào backend; /actuator/env phải rơi về frontend (trả trang React), không ra JSON của Spring
env_body=$(curl -sS "$BASE/actuator/env")
grep -q '<div id="root">' <<<"$env_body" || fail "/actuator/env lộ ra ngoài qua Ingress"

headers=$(curl -fsS -D - -o /dev/null "$BASE/")
grep -qi '^x-frame-options: DENY' <<<"$headers" || fail "thiếu header X-Frame-Options"
grep -qi '^x-content-type-options: nosniff' <<<"$headers" || fail "thiếu header X-Content-Type-Options"

# HPA phải đọc được CPU từ metrics-server (lần đầu mất ~1 phút)
for _ in $(seq 1 30); do
  cpu=$(kubectl -n "$NAMESPACE" get hpa "$RELEASE-backend" -o jsonpath='{.status.currentMetrics[0].resource.current.averageUtilization}')
  [[ -n "$cpu" ]] && break
  sleep 5
done
[[ -n "$cpu" ]] || fail "HPA backend chưa có số liệu CPU (metrics-server?)"
echo "HPA backend: CPU ${cpu}%"

# NetworkPolicy: pod frontend không được nối tới Postgres, pod backend thì được.
# CHECK_NETPOL=0 để bỏ qua khi kernel thiếu nfqueue (kindnet không áp được policy).
if [[ "${CHECK_NETPOL:-1}" == 1 ]]; then
  if kubectl -n "$NAMESPACE" exec "deploy/$RELEASE-frontend" -- timeout 3 nc -z "$RELEASE-db" 5432 2>/dev/null; then
    fail "NetworkPolicy: frontend nối được tới Postgres"
  fi
  kubectl -n "$NAMESPACE" exec "deploy/$RELEASE-backend" -c backend -- bash -c "exec 3<>/dev/tcp/$RELEASE-db/5432" \
    || fail "backend không nối được Postgres"
  echo "NetworkPolicy OK: chỉ backend nối được db"
fi

echo "Smoke test OK"
