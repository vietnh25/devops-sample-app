#!/usr/bin/env bash
# Dựng cluster kind, cài add-on rồi cài app bằng Helm chart (values-dev): ./k8s/kind/up.sh  →  http://localhost:8081
# Chạy lại nhiều lần được: cluster đã có thì giữ nguyên, chỉ build + load image + apply lại.
# Biến môi trường:
#   SKIP_BUILD=1   dùng image devops-sample-app/{backend,frontend}:local đã có sẵn, không build lại
#   CLUSTER_NAME   mặc định devops-sample-app
#   KIND_CONFIG    file cấu hình kind khác k8s/kind/cluster.yaml
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-devops-sample-app}"
NAMESPACE=devops-sample-app
RELEASE=devops-sample-app
CHART_DIR=charts/devops-sample-app
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APP_IMAGES=(devops-sample-app/backend:local devops-sample-app/frontend:local)

log() { printf '\n==> %s\n' "$*"; }

for bin in docker kind kubectl helm; do
  command -v "$bin" >/dev/null || { echo "Thiếu $bin, xem k8s/README.md" >&2; exit 1; }
done

if grep -qx "$CLUSTER_NAME" <<<"$(kind get clusters 2>/dev/null)"; then
  log "Cluster $CLUSTER_NAME đã có, dùng lại"
else
  log "Tạo cluster kind $CLUSTER_NAME (1 control-plane + 2 worker)"
  kind create cluster --name "$CLUSTER_NAME" --config "${KIND_CONFIG:-$ROOT/k8s/kind/cluster.yaml}" --wait 120s
fi
kubectl config use-context "kind-$CLUSTER_NAME" >/dev/null

if [[ "${SKIP_BUILD:-0}" != 1 ]]; then
  log "Build image backend và frontend"
  docker build -t devops-sample-app/backend:local "$ROOT"
  docker build -t devops-sample-app/frontend:local "$ROOT/frontend"
fi

# Image app chỉ có ở máy host nên phải nạp vào node; postgres/nginx node tự pull từ Docker Hub
log "Nạp image app vào các node"
kind load docker-image --name "$CLUSTER_NAME" "${APP_IMAGES[@]}"

log "Cài add-on: Traefik (Ingress controller) + metrics-server (cho HPA)"
kubectl apply -k "$ROOT/k8s/kind/addons"
kubectl -n traefik rollout status deployment/traefik --timeout=180s
kubectl -n kube-system rollout status deployment/metrics-server --timeout=180s

log "Cài/nâng cấp Helm release $RELEASE (values-dev.yaml)"
existed=0
helm -n "$NAMESPACE" status "$RELEASE" >/dev/null 2>&1 && existed=1
helm upgrade --install "$RELEASE" "$ROOT/$CHART_DIR" \
  --namespace "$NAMESPACE" --create-namespace \
  -f "$ROOT/$CHART_DIR/values-dev.yaml"
if [[ "$existed" == 1 ]]; then
  # Tag :local không đổi giữa các lần build nên phải restart để pod nhận image mới
  kubectl -n "$NAMESPACE" rollout restart "deployment/$RELEASE-backend" "deployment/$RELEASE-frontend"
fi

log "Chờ các workload sẵn sàng"
kubectl -n "$NAMESPACE" rollout status "statefulset/$RELEASE-db" --timeout=180s
for d in backend frontend; do
  kubectl -n "$NAMESPACE" rollout status "deployment/$RELEASE-$d" --timeout=300s
done

kubectl -n "$NAMESPACE" get pods,ingress,hpa -o wide
log "Xong: http://localhost:8081  (API: http://localhost:8081/api/notes)"
