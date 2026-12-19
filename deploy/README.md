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

## Tự động deploy khi merge vào main (docker compose + GHCR)

Workflow `.github/workflows/deploy.yml`: mỗi lần merge vào `main` sẽ build image backend/frontend,
đẩy lên GHCR với tag = 12 ký tự đầu của commit SHA, rồi chạy **Ansible** (`ansible/playbooks/deploy.yml`,
role `app_deploy`) qua SSH vào VM: upload release, backup DB, `docker compose up --wait`, smoke test qua
Nginx; nếu bản mới lỗi thì **tự quay về bản đang chạy** và job báo đỏ. Chi tiết role: [ansible/README.md](../ansible/README.md).

### Chuẩn bị VM (một lần)

Dùng playbook `ansible/playbooks/prepare-vm.yml`: cài Docker, tạo user `deployer` (nhóm docker) kèm khoá SSH,
bật UFW, tạo `/opt/devops-sample-app/shared/.env` với mật khẩu DB ngẫu nhiên.

```bash
# Khoá SSH riêng cho GitHub Actions
ssh-keygen -t ed25519 -N '' -C github-deploy -f deploy_key

cd ansible
cp inventory/hosts.example.yml inventory/hosts.yml        # sửa IP VM, user sudo
DEPLOYER_PUBKEY="$(cat ../deploy_key.pub)" ansible-playbook playbooks/prepare-vm.yml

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
Runner self-hosted cần `python3-venv` (`sudo apt install python3-venv`) để job cài Ansible.

Image trên GHCR được VM kéo bằng token tạm của chính job (không cần PAT), token hết hạn khi job xong.

### Rollback

- **Trên GitHub:** Actions → *Deploy* → *Run workflow* → `action = rollback`.
  Để trống `version` = về bản chạy tốt gần nhất trước bản hiện tại; hoặc điền SHA (ngắn cũng được).
- **Từ máy có Ansible:** `ansible-playbook playbooks/deploy.yml -e app_deploy_action=rollback [-e app_rollback_to=<sha>]`
  (chạy trong thư mục `ansible/`, inventory trỏ tới VM với user `deployer`).
- Deploy lại một commit cũ đã bị xoá khỏi VM (chỉ giữ 10 release): *Run workflow* → `action = deploy`, `version = <sha>`.
- Xem trạng thái: `-e app_deploy_action=status` (bản đang chạy, bản sẽ rollback về, lịch sử, container); workflow cũng ghi vào Summary của job.

Lưu ý DB: Flyway chỉ chạy migration tiến. Bản cũ vẫn chạy được trên schema mới nếu migration
chỉ *thêm* (cột/bảng mới); migration xoá/đổi tên cột thì rollback app chưa đủ, phải khôi phục từ
`/opt/devops-sample-app/backups/*.sql.gz` (tạo tự động trước mỗi lần deploy/rollback).

Kiểm thử cục bộ toàn bộ kịch bản (cần Docker, ansible-core và image đã build): `ansible/tests/test-deploy-rollback.sh`.
CI chạy script này trong job `docker-build`.
