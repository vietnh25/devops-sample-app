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
