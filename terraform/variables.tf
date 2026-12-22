variable "region" {
  description = "AWS region"
  type        = string
  default     = "ap-southeast-1"
}

variable "name" {
  description = "Tên app, dùng làm tiền tố tài nguyên"
  type        = string
  default     = "devops-sample-app"
}

variable "environment" {
  description = "Môi trường (dev, prod...). Tên ALB/target group giới hạn 32 ký tự"
  type        = string
  default     = "dev"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,7}$", var.environment))
    error_message = "environment gồm 2-8 ký tự thường hoặc số, bắt đầu bằng chữ."
  }
}

# ---------- Mạng ----------
variable "vpc_cidr" {
  description = "CIDR /16 của VPC"
  type        = string
  default     = "10.20.0.0/16"
}

variable "az_count" {
  description = "Số Availability Zone (ALB và RDS cần ít nhất 2)"
  type        = number
  default     = 2

  validation {
    condition     = var.az_count >= 2 && var.az_count <= 3
    error_message = "az_count phải là 2 hoặc 3."
  }
}

variable "nat_per_az" {
  description = "true = mỗi AZ một NAT Gateway (chịu lỗi AZ, tốn tiền hơn); false = dùng chung một cái"
  type        = bool
  default     = false
}

# ---------- ALB ----------
variable "certificate_arn" {
  description = "ARN chứng chỉ ACM cùng region. Có giá trị = bật HTTPS và chuyển hướng 80 → 443; null = chỉ HTTP"
  type        = string
  default     = null
}

variable "allowed_cidrs" {
  description = "Dải IP được vào ALB"
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

# ---------- App ----------
variable "compute" {
  description = "Nơi chạy app: ec2 (ASG + Docker) hoặc fargate (ECS, deploy bằng workflow Deploy ECS)"
  type        = string
  default     = "ec2"

  validation {
    condition     = contains(["ec2", "fargate"], var.compute)
    error_message = "compute phải là ec2 hoặc fargate."
  }
}

variable "image_tag" {
  description = "Tag image GHCR của backend và frontend = 12 ký tự đầu commit SHA (workflow Release tạo ra)"
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{12}$", var.image_tag))
    error_message = "image_tag phải là 12 ký tự đầu của commit SHA, không dùng main/latest."
  }
}

variable "image_repository" {
  description = "Tiền tố image, phía sau là /backend và /frontend"
  type        = string
  default     = "ghcr.io/vietnh25/devops-sample-app"
}

variable "instance_type" {
  description = "Loại EC2, phải là x86_64 vì image chỉ build cho amd64"
  type        = string
  default     = "t3.small"
}

variable "asg_min_size" {
  description = "Số EC2 tối thiểu"
  type        = number
  default     = 2
}

variable "asg_max_size" {
  description = "Số EC2 tối đa"
  type        = number
  default     = 4

  validation {
    condition     = var.asg_max_size >= var.asg_min_size
    error_message = "asg_max_size phải >= asg_min_size."
  }
}

variable "cpu_target" {
  description = "ASG tự thêm/bớt máy để giữ CPU trung bình quanh mức này (%)"
  type        = number
  default     = 60
}

variable "log_retention_days" {
  description = "Số ngày giữ log container trên CloudWatch"
  type        = number
  default     = 14
}

# ---------- ECS Fargate (chỉ dùng khi compute = "fargate") ----------
variable "fargate_backend" {
  description = "Cỡ task (CPU unit, MB) và số task tối thiểu/tối đa của backend"
  type        = object({ cpu = number, memory = number, min = number, max = number })
  default     = { cpu = 512, memory = 1024, min = 2, max = 4 }
}

variable "fargate_frontend" {
  description = "Cỡ task và số task của frontend"
  type        = object({ cpu = number, memory = number, min = number, max = number })
  default     = { cpu = 256, memory = 512, min = 2, max = 4 }
}

variable "github_subject" {
  description = "Phần đầu claim sub trong token OIDC của repo. Repo tạo sau 15/07/2026 có kèm ID số của owner và repo"
  type        = string
  default     = "repo:vietnh25@48313429/devops-sample-app@1491977946"
}

variable "create_github_oidc_provider" {
  description = "false nếu tài khoản AWS đã có provider token.actions.githubusercontent.com (ví dụ môi trường khác đã tạo)"
  type        = bool
  default     = true
}

# ---------- RDS ----------
variable "db_engine_version" {
  description = "Phiên bản PostgreSQL. Chỉ ghi major để RDS tự chọn và tự nâng minor"
  type        = string
  default     = "18"
}

variable "db_instance_class" {
  description = "Loại máy RDS"
  type        = string
  default     = "db.t4g.micro"
}

variable "db_allocated_storage" {
  description = "Dung lượng ban đầu (GB)"
  type        = number
  default     = 20
}

variable "db_max_allocated_storage" {
  description = "RDS tự tăng ổ đĩa tới mức này (GB)"
  type        = number
  default     = 100
}

variable "db_multi_az" {
  description = "true = có bản standby ở AZ khác, tự failover"
  type        = bool
  default     = false
}

variable "db_backup_retention_days" {
  description = "Số ngày giữ backup tự động"
  type        = number
  default     = 7
}

variable "db_password_version" {
  description = "Tăng thêm 1 để sinh mật khẩu DB mới; ASG tự thay máy để nhận mật khẩu"
  type        = number
  default     = 1
}

variable "deletion_protection" {
  description = "Chặn xoá ALB và RDS; đồng thời bắt buộc tạo snapshot cuối khi xoá RDS"
  type        = bool
  default     = true
}
