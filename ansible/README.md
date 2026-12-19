# Ansible: chuẩn bị VM và deploy app

| Playbook | Việc làm | Chạy bằng |
|---|---|---|
| `playbooks/prepare-vm.yml` | Cài Docker, tạo user + SSH key + sudo, cứng hoá sshd, bật UFW, tạo thư mục app và `shared/.env` | user có sudo (lần đầu) |
| `playbooks/deploy.yml` | Deploy / rollback / xem trạng thái stack docker compose | `deployer` (không sudo), workflow Deploy gọi |

Yêu cầu máy chạy Ansible: `ansible-core` 2.18+ và collections trong `requirements.yml`.
VM: Ubuntu 24.04 / 26.04, có Python 3 (mặc định đã có).

```bash
cd ansible
pip install 'ansible-core>=2.18' && ansible-galaxy collection install -r requirements.yml
cp inventory/hosts.example.yml inventory/hosts.yml   # sửa IP, user
```

## prepare-vm.yml

```bash
DEPLOYER_PUBKEY="$(cat ~/.ssh/deploy_key.pub)" ansible-playbook playbooks/prepare-vm.yml
ansible-playbook playbooks/prepare-vm.yml -t firewall --check --diff   # xem trước thay đổi firewall
```

Tag: `docker`, `users`, `firewall`, `app`. Biến chính ở `inventory/group_vars/app.yml`.

| Role | Nội dung | Biến hay đổi |
|---|---|---|
| `docker` | Repo chính thức download.docker.com (docker-ce, compose/buildx plugin), `daemon.json` giới hạn log 10 MB × 3, `live-restore` | `docker_install_method: official \| distro` (distro = gói Ubuntu khi VM không ra được download.docker.com) |
| `users` | Tạo user, nhóm phụ, `authorized_keys` (exclusive), sudo không mật khẩu qua `/etc/sudoers.d` (có `visudo -c`), thu hồi sudo khi bỏ cờ | `users_accounts` |
| | Tắt đăng nhập mật khẩu + root (`sshd_config.d/60-hardening.conf`, kiểm tra `sshd -t`) **chỉ khi đã có ít nhất một user sudo có key**, tránh tự khoá | `users_ssh_hardening` |
| `firewall` | UFW: chặn vào mặc định, mở SSH (`limit` khi mở cho mọi nguồn), mở cổng dịch vụ trên host | `firewall_ssh_from`, `firewall_allow` |
| | **Cổng Docker**: Docker ghi iptables riêng nên cổng publish đi vòng qua UFW. Role thêm rule vào chain `DOCKER-USER` (trong `/etc/ufw/after.rules`): traffic từ card mạng ngoài vào container bị chặn, trừ cổng host khai báo | `firewall_docker_ports`, `firewall_external_interfaces` |
| `app_host` | `/opt/devops-sample-app/{shared,releases,backups}` thuộc `deployer`; `shared/.env` sinh mật khẩu DB ngẫu nhiên **chỉ lần đầu**, không ghi đè | `app_http_port`, `app_postgres_password` |

Mở thêm cổng Docker, vd. chỉ cho LB 192.168.1.101 vào cổng 8080:

```yaml
firewall_docker_ports:
  - { port: 8080, proto: tcp, from: [192.168.1.101] }
```

Lưu ý: rule `DOCKER-USER` chỉ áp dụng IPv4 và backend iptables của Docker (mặc định). Nếu bật IPv6 cho Docker
hoặc chuyển Docker sang nftables, cần thêm rule tương ứng.

## deploy.yml (role `app_deploy`)

Thay cho `deploy.sh` cũ, giữ nguyên cấu trúc thư mục trên VM nên chuyển sang không cần làm gì thêm:

```
/opt/devops-sample-app/
  shared/.env          mật khẩu DB, HTTP_PORT
  releases/<id>/       compose.yaml, docker/nginx/nginx.conf, release.env
  current -> releases/<id>
  history.log          <thời gian> <id> <deploy|rollback|auto-rollback> <ok|failed|rolledback>
  backups/*.sql.gz     pg_dump trước mỗi lần chuyển release (giữ 10 bản)
```

```bash
# Deploy (workflow tự truyền các biến này)
ansible-playbook playbooks/deploy.yml -e app_release=<sha12> \
  -e app_backend_image=ghcr.io/<repo>/backend:<sha12> -e app_frontend_image=ghcr.io/<repo>/frontend:<sha12>
# Rollback về bản chạy tốt gần nhất, hoặc về SHA chỉ định (gõ ngắn cũng được)
ansible-playbook playbooks/deploy.yml -e app_deploy_action=rollback [-e app_rollback_to=<sha>]
# Trạng thái
ansible-playbook playbooks/deploy.yml -e app_deploy_action=status
```

Luồng deploy: upload release → backup DB của bản đang chạy → `docker compose up --wait` → smoke test
`/actuator/health` (UP) và trang chủ qua Nginx → trỏ `current`. Lỗi ở bất kỳ bước nào: ghi `failed`, in 50 dòng
log, **tự kích hoạt lại bản trước** rồi báo lỗi (job đỏ). Rollback lùi về bản cũ hơn sẽ đánh dấu bản vừa rời là
`rolledback` để lần rollback sau không quay lại đúng bản lỗi.

Đăng nhập registry: đặt `app_registry_user` / `app_registry_password` (workflow dùng token tạm của job),
role luôn `docker logout` khi xong.

Kiểm thử (cần Docker + image `devops-sample-app/{backend,frontend}:local` từ `docker compose build`):

```bash
ansible/tests/test-deploy-rollback.sh
```
