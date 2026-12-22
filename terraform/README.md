# Hạ tầng AWS: ALB + (ECS Fargate hoặc ASG) + RDS PostgreSQL

```
Internet → ALB (subnet public) → EC2 trong ASG (subnet app) → RDS PostgreSQL 18 (subnet db)
                                   nginx → frontend / backend
```

App chạy ở đâu do biến `compute` quyết định:

| `compute` | App chạy trên | Deploy bản mới | File đang dùng |
|---|---|---|---|
| `fargate` | ECS Fargate, image từ ECR | Tự động bằng workflow **Deploy ECS** | `dev.tfvars` |
| `ec2` (mặc định) | EC2 trong ASG, image từ GHCR | `terraform apply` với `image_tag` mới | `prod.tfvars` |

Với `fargate`, ALB chia thẳng: `/api/*` và `/actuator/health` vào service `backend`, còn lại vào `frontend`; ASG giữ ở 0 máy.
Đổi `compute` trên môi trường đang chạy sẽ gián đoạn vài phút, tới khi bên mới healthy.

Với `ec2`, mỗi EC2 (Amazon Linux 2023) khi khởi động tự cài Docker, lấy mật khẩu DB từ Secrets Manager rồi chạy 3 container
nginx, frontend, backend từ image GHCR. Cấu hình Nginx dùng chung với docker compose.

| File | Nội dung |
|---|---|
| `network.tf` | VPC, 3 lớp subnet, NAT |
| `security.tf` | Security group: ALB → EC2 → RDS |
| `alb.tf` | ALB, target group, HTTP/HTTPS |
| `app.tf`, `user-data.sh.tftpl` | IAM, launch template, ASG, tự scale theo CPU |
| `ecs.tf` | ECR, ECS cluster, task definition, service, tự scale (`compute = "fargate"`) |
| `github-oidc.tf` | Role cho GitHub Actions deploy bằng OIDC |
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

## Pipeline ECR + ECS Fargate
```
merge main → OIDC vào AWS → build → ECR (tag = 12 ký tự SHA) → backend → frontend → smoke test
```
Bản mới không healthy thì ECS tự quay về bản trước và workflow báo đỏ. Không có access key AWS nào lưu trong GitHub.

Thiết lập một lần, sau khi `apply` với `dev.tfvars` (lần đầu ECR còn trống nên app chạy tạm bằng image GHCR `image_tag`):

```bash
R=vietnh25/devops-sample-app
# Chỉ cho nhánh main dùng environment này, vì role AWS tin mọi job chạy trong nó
gh api -X PUT repos/$R/environments/aws-dev \
  -F 'deployment_branch_policy[protected_branches]=false' -F 'deployment_branch_policy[custom_branch_policies]=true'
gh api -X POST repos/$R/environments/aws-dev/deployment-branch-policies -f name=main

gh variable set AWS_DEPLOY_ROLE_ARN -R $R --env aws-dev --body "$(terraform output -raw github_deploy_role_arn)"
gh variable set APP_URL             -R $R --env aws-dev --body "$(terraform output -raw app_url)"
gh variable set ECS_ENV             -R $R --body dev     # bật tự deploy khi merge main
gh workflow run deploy-ecs.yml      -R $R                # chạy lần đầu, không cần chờ merge
```

- Rollback: Actions → **Deploy ECS** → Run workflow, `version` = SHA cũ.
- Đổi CPU, RAM, biến môi trường: `apply` tạo revision mới nhưng chưa chạy; chạy lại **Deploy ECS** để áp dụng.
- Môi trường thứ hai trong cùng tài khoản AWS: thêm `create_github_oidc_provider = false`.
- Fork hoặc đổi tên repo: sửa `github_subject`. Repo tạo sau 15/07/2026 có ID trong claim `sub`:
  `gh api repos/<owner>/<repo> --jq '"repo:\(.owner.login)@\(.owner.id)/\(.name)@\(.id)"'`.
- `allowed_cidrs` không cho runner GitHub vào ALB thì bỏ `APP_URL`, workflow sẽ bỏ qua smoke test.

## Việc thường làm
| Việc | Cách làm |
|---|---|
| Deploy bản mới / rollback (`ec2`) | `apply` với `image_tag` khác. ASG thay máy cuốn chiếu, máy mới healthy rồi mới bỏ máy cũ |
| Theo dõi lần thay máy (`ec2`) | `aws autoscaling describe-instance-refreshes --auto-scaling-group-name $(terraform output -raw asg_name)` |
| Bật HTTPS | Tạo chứng chỉ ACM cùng region, đặt `certificate_arn`, trỏ domain về `alb_dns_name` |
| Đổi mật khẩu DB | Tăng `db_password_version` rồi `apply`. App có thể lỗi kết nối DB vài phút, tới khi máy hoặc task mới lên xong |
| Vào máy (`ec2`) | `aws ssm start-session --target <instance-id>` (không mở SSH) |
| Xem log | `aws logs tail $(terraform output -raw log_group) --follow` |
| Xoá hết | `terraform destroy -var-file=dev.tfvars -var image_tag=...`. Prod phải `apply` với `deletion_protection=false` trước |

## Chi phí
Ước tính cho `dev.tfvars` ở Singapore: khoảng **130 USD/tháng** nếu chạy liên tục, chưa tính lưu lượng.
Lớn nhất là NAT Gateway (~43 USD), rồi 2 task Fargate (~34 USD), ALB và RDS (mỗi thứ ~18-19 USD). Dùng `compute = "ec2"` thì khoảng 115 USD. Lab xong nên `destroy`.

## Kiểm tra không cần AWS
```bash
terraform init -backend=false && terraform validate && terraform test
```

## Giới hạn hiện tại
- App dùng luôn user chính của RDS; production nên tạo user riêng ít quyền hơn.
- Image chỉ build cho amd64 nên chưa dùng được EC2 Graviton (`t4g`) hay Fargate ARM.
- Trên Fargate không có nginx reverse proxy nên thiếu gzip và các header bảo mật mà nginx đang thêm.
