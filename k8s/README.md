# Chạy app trên Kubernetes local (kind)

Dựng cluster 3 node (1 control-plane + 2 worker) trong Docker bằng [kind](https://kind.sigs.k8s.io/),
build image backend/frontend, deploy cả stack và mở ở **http://localhost:8081**.

```
máy host :8081 ──► NodePort 30080 ──► gateway (Nginx) ──┬─► frontend ×2 (React)
                                                       └─► backend ×2 (Spring Boot) ──► db (Postgres 18, PVC 1Gi)
```

## Cần cài
- Docker (Docker Desktop hoặc Docker Engine), cấp cho Docker ít nhất 4 GB RAM
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) ≥ 0.24 (để kindnet áp NetworkPolicy)
- kubectl (có sẵn kustomize)

## Chạy
```bash
./k8s/kind/up.sh          # tạo cluster nếu chưa có, build + nạp image, apply, chờ pod Ready
./k8s/kind/smoke-test.sh  # kiểm tra UI, /api/hello, ghi/đọc notes, chặn /actuator/*, NetworkPolicy
open http://localhost:8081

kubectl -n devops-sample-app get pods -o wide
kubectl -n devops-sample-app logs -f deploy/backend
./k8s/kind/down.sh        # xoá cluster
```
Sửa code rồi chạy lại `./k8s/kind/up.sh`: cluster giữ nguyên, image được build lại và backend/frontend rollout lại.
`SKIP_BUILD=1 ./k8s/kind/up.sh` chỉ apply lại manifest.

## Cấu trúc
| File | Nội dung |
|---|---|
| `base/` | Manifest dùng chung, không gắn với kind: Namespace, Postgres StatefulSet + PVC, backend/frontend Deployment 2 replica, gateway Nginx, NetworkPolicy |
| `base/gateway-nginx.conf` | Bản sao `docker/nginx/nginx.conf` (CI báo đỏ nếu 2 file lệch nhau) |
| `kind/cluster.yaml` | Cluster kind 3 node, map NodePort 30080 → `127.0.0.1:8081` |
| `kind/kustomization.yaml` | Overlay local: base + Secret `db-credentials` (mật khẩu chỉ dùng local) |
| `kind/up.sh`, `smoke-test.sh`, `down.sh` | Dựng, kiểm tra, xoá |

So với `compose.yaml`:
- `depends_on` → init container `wait-for-db` (backend chờ Postgres) và probe `startup/liveness/readiness` theo actuator.
- 2 network `backend`/`frontend` → NetworkPolicy `db-allow-backend-only`: chỉ pod backend nối được Postgres.
- `mem_limit: 768m` → `resources.limits.memory: 768Mi`; backend/frontend chạy non-root, drop mọi capability.
- Gateway dùng Nginx (NodePort) thay Ingress controller để chạy giống nhau trên kind, k3d hay cluster thật.

## Dùng k3d thay kind
Manifest trong `base/` không phụ thuộc kind. Với k3d (k3s có sẵn NetworkPolicy và local-path storage):
```bash
k3d cluster create devops-sample-app --agents 2 -p "8081:30080@server:0"
docker build -t devops-sample-app/backend:local . && docker build -t devops-sample-app/frontend:local frontend
k3d image import -c devops-sample-app devops-sample-app/backend:local devops-sample-app/frontend:local
kubectl apply -k k8s/kind        # overlay này chỉ thêm Secret, dùng được cho k3d
./k8s/kind/smoke-test.sh
k3d cluster delete devops-sample-app
```

## Lỗi hay gặp
- **Port 8081 đã dùng**: sửa `hostPort` trong `kind/cluster.yaml` rồi `down.sh` + `up.sh`, chạy smoke test với `BASE_URL=http://localhost:<port>`.
- **Pod `ErrImageNeverPull`/`ImagePullBackOff` cho image `:local`**: image chưa được nạp vào node, chạy lại `up.sh`.
- **Smoke test báo NetworkPolicy lỗi trên máy Linux cũ**: kernel thiếu module nfqueue nên kindnet không áp được policy; dùng `CHECK_NETPOL=0` hoặc thử k3d.
- **Host chỉ có cgroup v1** (Linux cũ, một số VM/WSL): Kubernetes ≥ 1.35 từ chối chạy. Nên nâng lên cgroup v2.
