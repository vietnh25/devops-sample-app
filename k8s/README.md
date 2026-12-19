# Chạy app trên Kubernetes local (kind)

Dựng cluster 3 node (1 control-plane + 2 worker) trong Docker bằng [kind](https://kind.sigs.k8s.io/),
cài Ingress controller và metrics-server, build image backend/frontend, cài app bằng [Helm chart](../charts/devops-sample-app/README.md) với `values-dev.yaml` và mở ở **http://localhost:8081**.

```
máy host :8081 ──► NodePort 30080 ──► Traefik (Ingress) ──┬─ /                 ─► frontend (React)          HPA 1-2 pod
                                                         ├─ /api              ─► backend (Spring Boot)     HPA 1-3 pod
                                                         └─ /actuator/health  ─► backend
                                                                                    │
                                                                                    ▼
                                                                    db: Postgres 18 StatefulSet, PVC 1Gi
```

## Cần cài
- Docker (Docker Desktop hoặc Docker Engine), cấp cho Docker ít nhất 4 GB RAM
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) ≥ 0.24 (để kindnet áp NetworkPolicy)
- kubectl và [helm](https://helm.sh/docs/intro/install/) ≥ 3.14

## Chạy
```bash
./k8s/kind/up.sh          # tạo cluster nếu chưa có, cài add-on, build + nạp image, helm upgrade --install, chờ pod Ready
./k8s/kind/smoke-test.sh  # UI, /api, ghi/đọc notes, actuator không lộ, header bảo mật, HPA có số liệu, NetworkPolicy
open http://localhost:8081

kubectl -n devops-sample-app get pods,ingress,hpa,pvc -o wide
kubectl -n devops-sample-app logs -f deploy/backend
./k8s/kind/down.sh        # xoá cluster
```
Sửa code rồi chạy lại `./k8s/kind/up.sh`: cluster giữ nguyên, image được build lại và backend/frontend rollout lại.
`SKIP_BUILD=1 ./k8s/kind/up.sh` chỉ cài lại chart (`helm -n devops-sample-app history devops-sample-app` để xem các lần cài).

### Xem autoscaling
```bash
kubectl -n devops-sample-app get hpa,pods -w     # terminal 1
./k8s/kind/load-test.sh 180 40                   # terminal 2: 40 luồng gọi /api/notes trong 180 giây
```
Với values-dev, backend scale từ 1 lên tối đa 3 pod khi CPU trung bình vượt 70% request, thêm tối đa 2 pod mỗi phút.
Hết tải khoảng 2 phút thì giảm về 1.

## Cấu trúc
| File | Nội dung |
|---|---|
| `../charts/devops-sample-app/` | Helm chart của app: backend, frontend, Postgres StatefulSet, Ingress, HPA, PDB, NetworkPolicy; `values-dev.yaml`, `values-prod.yaml` |
| `kind/cluster.yaml` | Cluster kind 3 node, map NodePort 30080 → `127.0.0.1:8081` |
| `kind/addons/` | Traefik v3 (Ingress controller, viết tay không cần chart, gắn header bảo mật + gzip) và metrics-server v0.9.2 |
| `kind/*.sh` | `up`, `smoke-test`, `load-test`, `down` |

So với `compose.yaml`:
- Service `nginx` → Ingress + Traefik. Header `X-Frame-Options`, `X-Content-Type-Options`, `Referrer-Policy` và gzip gắn ở entrypoint Traefik.
  `/actuator/*` khác `health` không vào backend mà rơi về frontend (trả trang React), nên không lộ actuator.
- `depends_on` → init container `wait-for-db` và probe `startup/liveness/readiness` theo actuator.
- 2 network `backend`/`frontend` → NetworkPolicy chỉ cho backend nối Postgres.
- Volume `db-data` → PVC của StatefulSet.
- Chọn Traefik vì ingress-nginx đã ngừng bảo trì từ 3/2026, và k3s/k3d có sẵn Traefik nên chart dùng chung được.

## Deploy lên cluster thật bằng GitOps (ArgoCD)
Merge vào `main` **không** chạm vào cluster. Workflow [Release](../.github/workflows/release.yml) chỉ build image
và sửa tag trong repo manifest [`devops-sample-app-manifests`](https://github.com/vietnh25/devops-sample-app-manifests);
ArgoCD trong cluster thấy commit mới và tự sync.

```
merge main ─► Release: build-images ─► GHCR  backend|frontend:<sha12>
                       update-manifest ─► repo manifest: apps/prod.yaml
                                            targetRevision: <sha>   (chart ghim cùng commit)
                                            backend/frontend.image.tag: <sha12>
ArgoCD (trong cluster) ── poll Git 3 phút ──► helm template chart@<sha> + values-prod.yaml + envs/prod/values.yaml
                                            ─► apply, prune, selfHeal
```

| | |
|---|---|
| CI cần gì | Secret Actions `MANIFEST_DEPLOY_KEY` (khoá SSH riêng; khoá public thêm vào repo manifest → Deploy keys, **tick Allow write access**). Không có kubeconfig, không SSH vào máy nào |
| Biến tuỳ chọn | `MANIFEST_REPO` (mặc định `<owner>/devops-sample-app-manifests`), `GITOPS_ENVS` (mặc định `prod`) |
| Rollback | Actions → Release → Run workflow, `version` = SHA cũ (image có sẵn thì không build lại); hoặc `git revert` commit deploy trong repo manifest |
| Lịch sử deploy | `git log -- apps/prod.yaml` trong repo manifest |
| Cài ArgoCD + bootstrap | Xem README của repo manifest |

Tạo deploy key cho CI:
```bash
ssh-keygen -t ed25519 -N '' -C gha-manifest -f gha-manifest
# repo manifest → Settings → Deploy keys → Add deploy key: dán gha-manifest.pub, tick "Allow write access"
gh secret set MANIFEST_DEPLOY_KEY -R vietnh25/devops-sample-app < gha-manifest
rm gha-manifest gha-manifest.pub
```
Script cập nhật tag: [`.github/scripts/gitops-set-version.sh`](../.github/scripts/gitops-set-version.sh) (chỉ sửa 3 giá trị, giữ comment).
Workflow `Deploy` cũ (VM + docker compose) vẫn còn nhưng chỉ chạy tay.

## Dùng k3d thay kind
k3s có sẵn Traefik, metrics-server, NetworkPolicy và local-path storage, nên không cần `kind/addons`:
```bash
k3d cluster create devops-sample-app --agents 2 -p "8081:80@loadbalancer"
docker build -t devops-sample-app/backend:local . && docker build -t devops-sample-app/frontend:local frontend
k3d image import -c devops-sample-app devops-sample-app/backend:local devops-sample-app/frontend:local
helm upgrade --install devops-sample-app charts/devops-sample-app -n devops-sample-app --create-namespace \
  -f charts/devops-sample-app/values-dev.yaml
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
