# Hạ tầng AWS: ALB + ASG + RDS PostgreSQL

```
Internet → ALB (subnet public) → EC2 trong ASG (subnet app) → RDS PostgreSQL 18 (subnet db)
                                   nginx → frontend / backend
```

Mỗi EC2 (Amazon Linux 2023) khi khởi động tự cài Docker, lấy mật khẩu DB từ Secrets Manager rồi chạy 3 container
nginx, frontend, backend từ image GHCR. Cấu hình Nginx dùng chung với docker compose.

| File | Nội dung |
|---|---|
| `network.tf` | VPC, 3 lớp subnet, NAT |
| `security.tf` | Security group: ALB → EC2 → RDS |
| `alb.tf` | ALB, target group, HTTP/HTTPS |
| `app.tf`, `user-data.sh.tftpl` | IAM, launch template, ASG, tự scale theo CPU |
| `database.tf` | RDS, mật khẩu trong Secrets Manager |
| `dev.tfvars`, `prod.tfvars` | Giá trị cho từng môi trường |

## Triển khai lần đầu
Cần Terraform >= 1.11, AWS CLI đã đăng nhập, và một bucket S3 giữ state (tạo một lần):

```bash
BUCKET=<ten-bucket-duy-nhat>
aws s3api create-bucket --bucket $BUCKET --region ap-southeast-1 \
  --create-bucket-configuration LocationConstraint=ap-southeast-1
aws s3api put-bucket-versioning --bucket $BUCKET --versioning-configuration Status=Enabled

cd terraform
cp backend.hcl.example backend.hcl      # điền tên bucket
terraform init -backend-config=backend.hcl
terraform plan  -var-file=dev.tfvars -var image_tag=<12 ký tự đầu SHA> -out=dev.tfplan
terraform apply dev.tfplan
curl "$(terraform output -raw app_url)/api/hello"
```

Chạy thêm môi trường khác thì dùng state riêng:
`terraform init -reconfigure -backend-config=backend.hcl -backend-config="key=devops-sample-app/prod.tfstate"`.

## Việc thường làm
| Việc | Cách làm |
|---|---|
| Deploy bản mới / rollback | `apply` với `image_tag` khác. ASG thay máy cuốn chiếu, máy mới healthy rồi mới bỏ máy cũ |
| Theo dõi lần thay máy | `aws autoscaling describe-instance-refreshes --auto-scaling-group-name $(terraform output -raw asg_name)` |
| Bật HTTPS | Tạo chứng chỉ ACM cùng region, đặt `certificate_arn`, trỏ domain về `alb_dns_name` |
| Đổi mật khẩu DB | Tăng `db_password_version` rồi `apply`. App có thể lỗi kết nối DB vài phút, tới khi máy mới lên xong |
| Vào máy | `aws ssm start-session --target <instance-id>` (không mở SSH) |
| Xem log | `aws logs tail $(terraform output -raw log_group) --follow` |
| Xoá hết | `terraform destroy -var-file=dev.tfvars -var image_tag=...`. Prod phải `apply` với `deletion_protection=false` trước |

## Chi phí
Ước tính cho `dev.tfvars` ở Singapore: khoảng **115 USD/tháng** nếu chạy liên tục, chưa tính lưu lượng.
Lớn nhất là NAT Gateway (~43 USD), rồi EC2, ALB và RDS (mỗi thứ ~18-19 USD). Lab xong nên `destroy`.

## Kiểm tra không cần AWS
```bash
terraform init -backend=false && terraform validate && terraform test
```

## Giới hạn hiện tại
- App dùng luôn user chính của RDS; production nên tạo user riêng ít quyền hơn.
- Image chỉ build cho amd64 nên chưa dùng được EC2 Graviton (`t4g`).
