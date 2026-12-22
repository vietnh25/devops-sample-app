output "app_url" {
  description = "Địa chỉ mở app. Khi bật HTTPS, trỏ domain (CNAME/alias) về alb_dns_name"
  value       = "http://${aws_lb.this.dns_name}"
}

output "alb_dns_name" {
  value = aws_lb.this.dns_name
}

output "asg_name" {
  value = aws_autoscaling_group.app.name
}

output "db_endpoint" {
  value = aws_db_instance.this.endpoint
}

output "db_secret_arn" {
  description = "Secret chứa mật khẩu DB"
  value       = aws_secretsmanager_secret.db.arn
}

output "log_group" {
  value = aws_cloudwatch_log_group.app.name
}
