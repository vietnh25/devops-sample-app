#!/usr/bin/env bash
# Tạo tải lên backend qua Ingress để xem HPA scale: ./k8s/kind/load-test.sh [giây] [số luồng]
# Mở terminal khác chạy: kubectl -n devops-sample-app get hpa,pods -w
set -euo pipefail
DURATION="${1:-180}"
WORKERS="${2:-40}"
BASE="${BASE_URL:-http://localhost:8081}"
NAMESPACE=devops-sample-app
RELEASE=devops-sample-app

echo "Bắn tải $WORKERS luồng trong ${DURATION}s vào $BASE/api/notes"
end=$((SECONDS + DURATION))
worker() { while (( SECONDS < end )); do curl -s -o /dev/null "$BASE/api/notes"; done; }
for _ in $(seq 1 "$WORKERS"); do worker & done

while (( SECONDS < end )); do
  kubectl -n "$NAMESPACE" get hpa "$RELEASE-backend" --no-headers \
    -o custom-columns='CPU%:.status.currentMetrics[0].resource.current.averageUtilization,REPLICAS:.status.currentReplicas,DESIRED:.status.desiredReplicas'
  sleep 15
done
wait
echo "Hết tải. HPA sẽ giảm về minReplicas sau khoảng 2 phút (scaleDown.stabilizationWindowSeconds)."
