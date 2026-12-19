# Chạy app trên Kubernetes local (kind)

Dựng cluster 3 node (1 control-plane + 2 worker) trong Docker bằng [kind](https://kind.sigs.k8s.io/),
cài Ingress controller và metrics-server, build image backend/frontend, deploy cả stack và mở ở **http://localhost:8081**.

```
máy host :8081 ──► NodePort 30080 ──► Traefik (Ingress) ──┬─ /                 ─► frontend (React)          HPA 2-4 pod
                                                         ├─ /api              ─► backend (Spring Boot)     HPA 2-5 pod
                                                         └─ /actuator/health  ─► backend
                                                                                    │
                                                                                    ▼
                                                                    db: Postgres 18 StatefulSet, PVC 1Gi
```

## Cần cài
- Docker (Docker Desktop hoặc Docker Engine), cấp cho Docker ít nhất 4 GB RAM
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) ≥ 0.24 (để kindnet áp NetworkPolicy)
- kubectl (có sẵn kustomize). Không cần helm.

## Chạy
```bash
./k8s/kind/up.sh          # tạo cluster nếu chưa có, cài add-on, build + nạp image, apply, chờ pod Ready
./k8s/kind/smoke-test.sh  # UI, /api, ghi/đọc notes, actuator không lộ, header bảo mật, HPA có số liệu, NetworkPolicy
open http://localhost:8081

kubectl -n devops-sample-app get pods,ingress,hpa,pvc -o wide
kubectl -n devops-sample-app logs -f deploy/backend
./k8s/kind/down.sh        # xoá cluster
```
Sửa code rồi chạy lại `./k8s/kind/up.sh`: cluster giữ nguyên, image được build lại và backend/frontend rollout lại.
`SKIP_BUILD=1 ./k8s/kind/up.sh` chỉ apply lại manifest.

### Xem autoscaling
```bash
kubectl -n devops-sample-app get hpa,pods -w     # terminal 1
./k8s/kind/load-test.sh 180 40                   # terminal 2: 40 luồng gọi /api/notes trong 180 giây
```
Backend scale từ 2 lên tối đa 5 pod khi CPU trung bình vượt 70% request (250m), thêm tối đa 2 pod mỗi phút.
Hết tải khoảng 2 phút thì giảm về 2.

## Cấu trúc
| File | Nội dung |
|---|---|
| `base/db.yaml` | Postgres StatefulSet: `volumeClaimTemplates` (PVC `data-db-0`), headless Service `db-headless` cho DNS ổn định `db-0.db-headless`, Service `db` cho app, giữ PVC khi xoá StatefulSet |
| `base/backend.yaml`, `frontend.yaml` | Deployment (số pod do HPA quản lý), probe, non-root, init container `wait-for-db` |
| `base/ingress.yaml` | Ingress class `traefik`: `/api` và `/actuator/health` → backend, còn lại → frontend |
| `base/autoscaling.yaml` | HPA theo CPU + PodDisruptionBudget cho backend, frontend |
| `base/network-policy.yaml` | Chỉ pod backend nối được Postgres |
| `kind/cluster.yaml` | Cluster kind 3 node, map NodePort 30080 → `127.0.0.1:8081` |
| `kind/addons/` | Traefik v3 (Ingress controller, viết tay không cần helm, gắn header bảo mật + gzip) và metrics-server v0.9.2 |
| `kind/kustomization.yaml` | Overlay local: base + Secret `db-credentials` (mật khẩu chỉ dùng local) |
| `kind/*.sh` | `up`, `smoke-test`, `load-test`, `down` |

So với `compose.yaml`:
- Service `nginx` → Ingress + Traefik. Header `X-Frame-Options`, `X-Content-Type-Options`, `Referrer-Policy` và gzip gắn ở entrypoint Traefik.
  `/actuator/*` khác `health` không vào backend mà rơi về frontend (trả trang React), nên không lộ actuator.
- `depends_on` → init container `wait-for-db` và probe `startup/liveness/readiness` theo actuator.
- 2 network `backend`/`frontend` → NetworkPolicy `db-allow-backend-only`.
- Volume `db-data` → PVC của StatefulSet.
- Chọn Traefik vì ingress-nginx đã ngừng bảo trì từ 3/2026, và k3s/k3d có sẵn Traefik nên manifest dùng chung được.

## Dùng k3d thay kind
k3s có sẵn Traefik, metrics-server, NetworkPolicy và local-path storage, nên không cần `kind/addons`:
```bash
k3d cluster create devops-sample-app --agents 2 -p "8081:80@loadbalancer"
docker build -t devops-sample-app/backend:local . && docker build -t devops-sample-app/frontend:local frontend
k3d image import -c devops-sample-app devops-sample-app/backend:local devops-sample-app/frontend:local
kubectl apply -k k8s/kind        # overlay này chỉ thêm Secret, dùng được cho k3d
./k8s/kind/smoke-test.sh
k3d cluster delete devops-sample-app
```
Lưu ý: Traefik của k3s không gắn header bảo mật như bản trong `kind/addons`, nên bước kiểm header của smoke test sẽ báo lỗi.

## Lỗi hay gặp
- **Port 8081 đã dùng**: sửa `hostPort` trong `kind/cluster.yaml` rồi `down.sh` + `up.sh`, chạy smoke test với `BASE_URL=http://localhost:<port>`.
- **HPA hiện `cpu: <unknown>`**: metrics-server cần khoảng 1 phút sau khi pod lên mới có số liệu; kiểm tra `kubectl top pods -n devops-sample-app`.
- **Pod `ErrImageNeverPull`/`ImagePullBackOff` cho image `:local`**: image chưa được nạp vào node, chạy lại `up.sh`.
- **Smoke test báo NetworkPolicy lỗi trên máy Linux cũ**: kernel thiếu module nfqueue nên kindnet không áp được policy; dùng `CHECK_NETPOL=0` hoặc thử k3d.
- **Host chỉ có cgroup v1** (Linux cũ, một số VM/WSL): Kubernetes ≥ 1.35 từ chối chạy. Nên nâng lên cgroup v2.
