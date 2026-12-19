# Helm chart devops-sample-app

Cài backend (Spring Boot), frontend (React) và PostgreSQL lên Kubernetes, kèm Ingress, HPA, PDB, NetworkPolicy.

```bash
# dev: cluster kind local (./k8s/kind/up.sh làm sẵn bước này)
helm upgrade --install devops-sample-app charts/devops-sample-app \
  -n devops-sample-app --create-namespace -f charts/devops-sample-app/values-dev.yaml

# prod: tạo Secret mật khẩu DB trước, truyền tag image (commit SHA 12 ký tự mà CD build)
kubectl create ns devops-sample-app
kubectl -n devops-sample-app create secret generic devops-sample-app-db \
  --from-literal=POSTGRES_PASSWORD="$(openssl rand -base64 24)"
helm upgrade --install devops-sample-app charts/devops-sample-app -n devops-sample-app \
  -f charts/devops-sample-app/values-prod.yaml \
  --set backend.image.tag=<sha12> --set frontend.image.tag=<sha12> --atomic --timeout 10m

helm -n devops-sample-app history devops-sample-app     # các bản đã cài
helm -n devops-sample-app rollback devops-sample-app    # quay về bản trước
```

## Tài nguyên tạo ra (release `devops-sample-app`)
| Tài nguyên | Tên | Bật/tắt |
|---|---|---|
| Deployment + Service backend | `devops-sample-app-backend` | luôn có |
| Deployment + Service frontend | `devops-sample-app-frontend` | luôn có |
| StatefulSet Postgres, Service `-db`, headless `-db-headless`, PVC `data-...-db-0` | `devops-sample-app-db` | `postgresql.enabled` |
| Secret mật khẩu DB | `devops-sample-app-db` | khi `database.existingSecret` trống |
| HPA, PDB backend/frontend | `devops-sample-app-backend`, `-frontend` | `<component>.autoscaling.enabled`, `<component>.pdb.enabled` |
| Ingress | `devops-sample-app` | `ingress.enabled` |
| NetworkPolicy chỉ backend nối DB | `devops-sample-app-db` | `networkPolicy.enabled` |

## dev và prod khác nhau ở đâu
| | `values-dev.yaml` | `values-prod.yaml` |
|---|---|---|
| Image | `devops-sample-app/*:local` build local | `ghcr.io/vietnh25/devops-sample-app/*`, **bắt buộc** `--set ...image.tag` (`requireImageTag`) |
| Backend HPA | 1-3 pod | 3-10 pod, rải đều theo node, PDB giữ ≥ 2 |
| Frontend HPA | 1-2 pod | 2-6 pod, PDB giữ ≥ 1 |
| Tài nguyên backend | request 100m / 384Mi | request 500m / 768Mi, limit 1Gi |
| Mật khẩu DB | ghi thẳng trong values (chỉ local) | Secret `devops-sample-app-db` tạo sẵn, không nằm trong git |
| Postgres | PVC 1Gi, xoá release là xoá dữ liệu | PVC 20Gi, giữ PVC khi xoá; có thể chuyển sang DB ngoài |
| Ingress | mọi host, HTTP | `app.example.com`, TLS qua cert-manager `letsencrypt-prod` |

Dùng DB ngoài (RDS...): `--set postgresql.enabled=false --set externalDatabase.host=<endpoint>`;
Secret `existingSecret` vẫn chứa `POSTGRES_PASSWORD` của DB đó.

## Kiểm tra
```bash
helm lint --strict charts/devops-sample-app -f charts/devops-sample-app/values-dev.yaml
helm template devops-sample-app charts/devops-sample-app -f charts/devops-sample-app/values-prod.yaml \
  --set backend.image.tag=x --set frontend.image.tag=x | less
```
CI (job `k8s-kind`) chạy `helm lint` cho cả 2 values, kiểm prod bị chặn khi thiếu tag, rồi cài values-dev lên kind và chạy smoke test.
