# devops-sample-app

Repo mẫu để luyện quy trình DevOps: app Spring Boot nhỏ, CI bằng GitHub Actions,
nhánh `main` được bảo vệ và mọi thay đổi đi qua Pull Request.

## Chạy cả stack bằng Docker Compose
Gồm 4 service: `nginx` (cổng duy nhất mở ra ngoài) → `frontend` (React) và `backend` (Spring Boot) → `db` (PostgreSQL 18).

```bash
cp .env.example .env          # đổi POSTGRES_PASSWORD
docker compose up -d --build  # chờ vài phút ở lần build đầu
open http://localhost:8080    # giao diện React
curl localhost:8080/api/hello
curl localhost:8080/api/notes
curl localhost:8080/actuator/health
docker compose logs -f backend
docker compose down           # thêm -v để xoá luôn dữ liệu Postgres
```

| Service | Image | Ghi chú |
|---|---|---|
| `nginx` | `nginx:stable-alpine` | `/` → frontend, `/api/` → backend, chặn `/actuator/*` trừ `health` ([cấu hình](docker/nginx/nginx.conf)) |
| `frontend` | build từ [`frontend/Dockerfile`](frontend/Dockerfile) | Vite build → Nginx unprivileged, SPA fallback |
| `backend` | build từ [`Dockerfile`](Dockerfile) | Maven build → JRE 21, layer tách theo dependency, chạy user `app` (uid 10001), có `HEALTHCHECK` |
| `db` | `postgres:18-alpine` | Volume `db-data`, chỉ nằm ở mạng `backend` nên nginx/frontend không chạm tới |

Schema DB do Flyway quản lý ở `src/main/resources/db/migration`.

## Chạy trên Kubernetes local (kind)
Cluster 3 node trong Docker: Ingress Traefik, backend/frontend tự scale bằng HPA, Postgres StatefulSet + PVC → http://localhost:8081.
```bash
./k8s/kind/up.sh && ./k8s/kind/smoke-test.sh
./k8s/kind/down.sh
```
App được cài bằng Helm chart [`charts/devops-sample-app`](charts/devops-sample-app/README.md) (values riêng cho dev và prod).
Chi tiết, cách dùng k3d thay kind: [k8s/README.md](k8s/README.md).

## Deploy (GitOps với ArgoCD)
Merge vào `main` → workflow **Release** build image lên GHCR (tag = 12 ký tự đầu SHA) rồi chỉ commit tag mới vào repo manifest
[`devops-sample-app-manifests`](https://github.com/vietnh25/devops-sample-app-manifests). ArgoCD trong cluster tự sync, CI không có quyền gì trên cluster.
Rollback = chạy lại Release với SHA cũ, hoặc `git revert` trong repo manifest. Chi tiết: [k8s/README.md](k8s/README.md#deploy-lên-cluster-thật-bằng-gitops-argocd).

## Hạ tầng AWS (Terraform)
ALB + ECS Fargate (hoặc Auto Scaling Group) + RDS PostgreSQL. Workflow **Deploy ECS** build, push image lên ECR và deploy lên Fargate khi merge `main`
(chỉ chạy sau khi đặt biến `ECS_ENV`). Cách dùng, chi phí: [terraform/README.md](terraform/README.md).

## Chạy local không dùng Docker
```bash
mvn verify            # build + test (test dùng H2, không cần Postgres)
java -jar target/app.jar   # cần Postgres ở localhost:5432, xem SPRING_DATASOURCE_* trong deploy/systemd/app.env.example
cd frontend && npm install && npm run dev   # http://localhost:5173, /api được proxy sang :8080
```

## Quy trình làm việc (GitHub Flow)
1. Tạo nhánh từ `main`: `git switch -c feat/ten-tinh-nang`
2. Commit theo Conventional Commits (`feat:`, `fix:`, `chore:` ...)
3. Push và mở PR vào `main`, điền PR template
4. CI (`build-and-test`, `lint-deploy-configs`, `docker-build`, `k8s-kind`) phải xanh
5. Giải quyết hết comment review, rồi **Squash and merge**
6. Nhánh tự xoá sau khi merge

## Luật bảo vệ nhánh `main` (ruleset)
| Luật | Giá trị |
|---|---|
| Bắt buộc Pull Request | Có |
| Số approval tối thiểu | 0 (repo cá nhân không tự approve được PR của mình; tăng lên 1 khi có thêm người) |
| Comment review phải được resolve | Có |
| Status check bắt buộc | `build-and-test`, `lint-deploy-configs` (nhánh phải cập nhật với `main`) |
| Lịch sử tuyến tính | Có (chỉ squash/rebase) |
| Cấm force push / xoá nhánh | Có |

## Cấu trúc
```
src/            app Spring Boot (Java 21) + Flyway migration
frontend/       app React (Vite) + Dockerfile
docker/         cấu hình Nginx reverse proxy cho docker compose
compose.yaml    stack nginx + frontend + backend + Postgres
charts/         Helm chart của app (values-dev, values-prod)
k8s/            cluster kind local: cấu hình, add-on, script
terraform/      hạ tầng AWS: ALB, ECS Fargate/ASG, RDS
deploy/         systemd, Nginx, logrotate, script vận hành
.github/        CI, Release (GitOps), CODEOWNERS, PR template, Dependabot
```

### Áp dụng ruleset
File [`.github/rulesets/protect-main.json`](.github/rulesets/protect-main.json) chứa đúng các luật trên.
Vào **Settings → Rules → Rulesets → New ruleset → Import a ruleset**, chọn file này rồi **Create**.
Hoặc dùng CLI: `gh api -X POST repos/<owner>/devops-sample-app/rulesets --input .github/rulesets/protect-main.json`

Thiết lập merge khuyến nghị (**Settings → General → Pull Requests**): chỉ bật *Allow squash merging*
và *Allow rebase merging*, bật *Automatically delete head branches*.
