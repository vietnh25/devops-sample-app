#!/usr/bin/env bash
# Kiểm tra stack trên kind qua cổng host 8081: frontend, API, ghi/đọc DB, chặn actuator, NetworkPolicy.
set -euo pipefail
BASE="${BASE_URL:-http://localhost:8081}"
NAMESPACE=devops-sample-app

grep -q '<div id="root">' <<<"$(curl -fsS "$BASE/")"
curl -fsS "$BASE/api/hello"; echo
note="k8s smoke $(date +%s)"
curl -fsS -X POST -H 'Content-Type: application/json' -d "{\"content\":\"$note\"}" "$BASE/api/notes"; echo
grep -q "$note" <<<"$(curl -fsS "$BASE/api/notes")"
curl -fsS "$BASE/actuator/health"; echo
code=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/actuator/env")
[[ "$code" == 404 ]] || { echo "/actuator/env phải trả 404, nhận $code" >&2; exit 1; }

# NetworkPolicy: pod gateway không được nối tới Postgres, pod backend thì được.
# CHECK_NETPOL=0 để bỏ qua khi kernel thiếu nfqueue (kindnet không áp được policy).
if [[ "${CHECK_NETPOL:-1}" == 1 ]]; then
  if kubectl -n "$NAMESPACE" exec deploy/gateway -- timeout 3 nc -z db 5432 2>/dev/null; then
    echo "NetworkPolicy lỗi: gateway nối được tới db:5432" >&2
    exit 1
  fi
  kubectl -n "$NAMESPACE" exec deploy/backend -c backend -- bash -c 'exec 3<>/dev/tcp/db/5432' \
    || { echo "backend không nối được db:5432" >&2; exit 1; }
  echo "NetworkPolicy OK: chỉ backend nối được db"
fi

echo "Smoke test OK"
