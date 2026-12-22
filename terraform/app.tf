data "aws_iam_policy_document" "assume_ec2" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "app" {
  statement {
    sid       = "ReadDbPassword"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.db.arn]
  }
  statement {
    sid       = "WriteContainerLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.app.arn}:*"]
  }
}

resource "aws_iam_role" "app" {
  name_prefix        = "${local.prefix}-"
  assume_role_policy = data.aws_iam_policy_document.assume_ec2.json
}

resource "aws_iam_role_policy" "app" {
  name   = "app"
  role   = aws_iam_role.app.id
  policy = data.aws_iam_policy_document.app.json
}

# Vào máy bằng Session Manager, không cần mở SSH hay giữ key
resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.app.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "app" {
  name_prefix = "${local.prefix}-"
  role        = aws_iam_role.app.name
}

resource "aws_cloudwatch_log_group" "app" {
  name              = "/${var.name}/${var.environment}"
  retention_in_days = var.log_retention_days
}

locals {
  db_url = "jdbc:postgresql://${aws_db_instance.this.endpoint}/${aws_db_instance.this.db_name}?sslmode=require"

  # compute = "fargate": giữ ASG nhưng không chạy máy nào, nên không tốn tiền EC2
  asg_min = var.compute == "ec2" ? var.asg_min_size : 0
  asg_max = var.compute == "ec2" ? var.asg_max_size : 0
}

resource "aws_launch_template" "app" {
  name_prefix            = "${local.prefix}-"
  image_id               = "resolve:ssm:/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
  instance_type          = var.instance_type
  vpc_security_group_ids = [aws_security_group.app.id]
  update_default_version = true

  user_data = base64encode(templatefile("${path.module}/user-data.sh.tftpl", {
    region           = var.region
    log_group        = aws_cloudwatch_log_group.app.name
    secret_arn       = aws_secretsmanager_secret.db.arn
    password_version = var.db_password_version
    db_url           = local.db_url
    db_username      = aws_db_instance.this.username
    backend_image    = "${var.image_repository}/backend:${var.image_tag}"
    frontend_image   = "${var.image_repository}/frontend:${var.image_tag}"
    # Dùng chung cấu hình Nginx với docker compose; sau ALB thì giao thức gốc nằm ở X-Forwarded-Proto
    nginx_conf = replace(file("${path.module}/../docker/nginx/nginx.conf"), "$scheme", "$http_x_forwarded_proto")
  }))

  iam_instance_profile {
    arn = aws_iam_instance_profile.app.arn
  }

  # IMDSv2, hop limit 1: container không lấy được credential của EC2
  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_type = "gp3"
      volume_size = 20
      encrypted   = true
    }
  }

  monitoring {
    enabled = true
  }

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = local.prefix }
  }
}

resource "aws_autoscaling_group" "app" {
  name                      = local.prefix
  min_size                  = local.asg_min
  max_size                  = local.asg_max
  vpc_zone_identifier       = [for s in aws_subnet.app : s.id]
  target_group_arns         = [aws_lb_target_group.app.arn]
  health_check_type         = "ELB"
  health_check_grace_period = 300
  default_instance_warmup   = 120

  # apply chỉ báo thành công khi đủ số máy tối thiểu đã healthy sau ALB
  min_elb_capacity          = local.asg_min
  wait_for_capacity_timeout = "15m"

  launch_template {
    id      = aws_launch_template.app.id
    version = aws_launch_template.app.latest_version
  }

  # Đổi image_tag = launch template mới = thay máy cuốn chiếu; lỗi thì tự quay lại bản cũ
  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 100
      max_healthy_percentage = 200
      auto_rollback          = true
    }
  }

  tag {
    key                 = "Name"
    value               = local.prefix
    propagate_at_launch = true
  }

  # Máy mới khởi động cần sẵn đường ra Internet, quyền IAM và luật tới DB
  depends_on = [
    aws_route.app_nat,
    aws_route_table_association.app,
    aws_iam_role_policy.app,
    aws_vpc_security_group_egress_rule.app_https,
    aws_vpc_security_group_egress_rule.app_to_db,
    aws_vpc_security_group_ingress_rule.db_from_app,
    aws_lb_listener.http,
  ]
}

resource "aws_autoscaling_policy" "cpu" {
  name                   = "${local.prefix}-cpu"
  autoscaling_group_name = aws_autoscaling_group.app.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    target_value = var.cpu_target
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
  }
}
