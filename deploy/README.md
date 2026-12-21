# Triển khai lên VM (Ubuntu)

```bash
sudo useradd --system --home /opt/app --shell /usr/sbin/nologin app
sudo mkdir -p /opt/app /var/log/app /etc/app && sudo chown app:app /opt/app /var/log/app
sudo cp target/app.jar /opt/app/
sudo cp deploy/systemd/app.env.example /etc/app/app.env
sudo cp deploy/systemd/app.service /etc/systemd/system/
sudo cp deploy/logrotate/app /etc/logrotate.d/app
sudo systemctl daemon-reload && sudo systemctl enable --now app

sudo cp deploy/nginx/app.conf /etc/nginx/conf.d/app.conf   # sửa server_name + đường dẫn cert
sudo nginx -t && sudo systemctl reload nginx
```

Health check: đặt `SLACK_WEBHOOK_URL` hoặc `TELEGRAM_BOT_TOKEN` + `TELEGRAM_CHAT_ID`, rồi thêm vào cron.

## Deploy lên VM (docker compose + GHCR), chạy tay

> Từ khi chuyển sang GitOps, merge vào `main` chỉ chạy workflow **Release** (build image + cập nhật repo manifest,
> ArgoCD deploy lên Kubernetes, xem [k8s/README.md](../k8s/README.md#deploy-lên-cluster-thật-bằng-gitops-argocd)).
> Workflow Deploy dưới đây chỉ còn chạy tay: Actions → Deploy → Run workflow, `action=deploy` hoặc `rollback`.

Workflow `.github/workflows/deploy.yml`: build image backend/frontend,
đẩy lên GHCR với tag = 12 ký tự đầu của commit SHA, rồi SSH vào VM chạy `deploy/scripts/deploy.sh`.
Script backup DB, chạy `docker compose up --wait`, smoke test qua Nginx; nếu bản mới lỗi thì
**tự quay về bản đang chạy** và job báo đỏ.

### Chuẩn bị VM (một lần)

```bash
# Docker Engine + compose plugin đã cài (xem skill lab-load-balancer/install-docker.sh)
sudo useradd -m -s /bin/bash deployer && sudo usermod -aG docker deployer
sudo mkdir -p /opt/devops-sample-app/shared && sudo chown -R deployer: /opt/devops-sample-app
sudo -u deployer tee /opt/devops-sample-app/shared/.env >/dev/null <<'ENV'
POSTGRES_DB=app
POSTGRES_USER=app
POSTGRES_PASSWORD=<mật-khẩu-mạnh>
HTTP_PORT=8080
ENV
sudo chmod 600 /opt/devops-sample-app/shared/.env

# Khoá SSH riêng cho GitHub Actions
ssh-keygen -t ed25519 -N '' -C github-deploy -f deploy_key
sudo -u deployer mkdir -p ~deployer/.ssh
cat deploy_key.pub | sudo -u deployer tee -a ~deployer/.ssh/authorized_keys
ssh-keyscan -p 22 <IP-hoặc-domain-VM>   # → giá trị DEPLOY_KNOWN_HOSTS
```

### Cấu hình trên GitHub

Settings → Environments → tạo `production` (có thể bật *Required reviewers* nếu muốn duyệt tay trước khi deploy).

| Loại | Tên | Giá trị |
|---|---|---|
| Secret | `DEPLOY_HOST` | IP/domain VM |
| Secret | `DEPLOY_USER` | `deployer` |
| Secret | `DEPLOY_SSH_KEY` | nội dung file `deploy_key` (khoá private) |
| Secret | `DEPLOY_KNOWN_HOSTS` | output `ssh-keyscan` ở trên |
| Variable (tuỳ chọn) | `DEPLOY_PORT` | mặc định `22` |
| Variable (tuỳ chọn) | `DEPLOY_APP_DIR` | mặc định `/opt/devops-sample-app` |
| Variable (tuỳ chọn) | `DEPLOY_RUNNER` | `self-hosted` nếu VM chỉ có IP LAN (vd. 192.168.1.x) |
| Variable (tuỳ chọn) | `APP_URL` | link hiện trên trang Environment |

Runner của GitHub không vào được IP LAN. Với VM lab nội bộ, cài
[self-hosted runner](https://docs.github.com/actions/hosting-your-own-runners) trên VM (hoặc một máy cùng mạng)
rồi đặt `DEPLOY_RUNNER=self-hosted`; `DEPLOY_HOST` khi đó có thể là `127.0.0.1`.

Image trên GHCR được VM kéo bằng token tạm của chính job (không cần PAT), token hết hạn khi job xong.

### Rollback

- **Trên GitHub:** Actions → *Deploy* → *Run workflow* → `action = rollback`.
  Để trống `version` = về bản chạy tốt gần nhất trước bản hiện tại; hoặc điền SHA (ngắn cũng được).
- **Trên VM:** `/opt/devops-sample-app/bin/deploy.sh rollback [sha]`
- Deploy lại một commit cũ đã bị xoá khỏi VM (chỉ giữ 10 release): *Run workflow* → `action = deploy`, `version = <sha>`.
- Xem trạng thái: `deploy.sh status` (bản đang chạy, bản sẽ rollback về, lịch sử, container).

Lưu ý DB: Flyway chỉ chạy migration tiến. Bản cũ vẫn chạy được trên schema mới nếu migration
chỉ *thêm* (cột/bảng mới); migration xoá/đổi tên cột thì rollback app chưa đủ, phải khôi phục từ
`/opt/devops-sample-app/backups/*.sql.gz` (tạo tự động trước mỗi lần deploy/rollback).

Kiểm thử cục bộ toàn bộ kịch bản (cần Docker và image đã build): `deploy/scripts/test-deploy-rollback.sh`.
CI chạy script này trong job `docker-build`.
