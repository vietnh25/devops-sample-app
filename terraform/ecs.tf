# ECS Fargate (compute = "fargate"): 2 service sau cùng ALB, không cần nginx reverse proxy
#   /api/*, /actuator/health → backend     còn lại → frontend
# Terraform dựng hạ tầng và bản chạy đầu tiên; các bản sau do workflow "Deploy ECS" triển khai.
locals {
  ecs_services = var.compute != "fargate" ? {} : {
    backend = {
      short       = "api" # tên target group giới hạn 32 ký tự
      health_path = "/actuator/health/readiness"
      grace       = 180
      size        = var.fargate_backend
      environment = [
        { name = "SPRING_DATASOURCE_URL", value = local.db_url },
        { name = "SPRING_DATASOURCE_USERNAME", value = aws_db_instance.this.username },
      ]
      secrets = [{ name = "SPRING_DATASOURCE_PASSWORD", valueFrom = aws_secretsmanager_secret.db.arn }]
      # Đổi mật khẩu DB thì chạy lại task để nhận mật khẩu mới
      triggers = { db_password_version = tostring(var.db_password_version) }
    }
    frontend = {
      short       = "web"
      health_path = "/"
      grace       = 60
      size        = var.fargate_frontend
      environment = []
      secrets     = []
      triggers    = {}
    }
  }
  ecs_count = var.compute == "fargate" ? 1 : 0
}

# ---------- ECR ----------
resource "aws_ecr_repository" "app" {
  for_each             = local.ecs_services
  name                 = "${local.prefix}/${each.key}"
  image_tag_mutability = "IMMUTABLE" # một tag = một image, rollback luôn ra đúng bản cũ
  force_delete         = !var.deletion_protection

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "app" {
  for_each   = aws_ecr_repository.app
  repository = each.value.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Giu 30 image moi nhat"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 30 }
      action       = { type = "expire" }
    }]
  })
}

# ---------- Mạng ----------
resource "aws_security_group" "ecs" {
  for_each    = local.ecs_services
  name_prefix = "${local.prefix}-${each.key}-"
  description = "ECS ${each.key}"
  vpc_id      = aws_vpc.this.id
  tags        = { Name = "${local.prefix}-${each.key}" }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_egress_rule" "alb_to_ecs" {
  for_each                     = aws_security_group.ecs
  security_group_id            = aws_security_group.alb.id
  referenced_security_group_id = each.value.id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
}

resource "aws_vpc_security_group_ingress_rule" "ecs_from_alb" {
  for_each                     = aws_security_group.ecs
  security_group_id            = each.value.id
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
}

resource "aws_vpc_security_group_egress_rule" "ecs_https" {
  for_each          = aws_security_group.ecs
  security_group_id = each.value.id
  description       = "ECR, GHCR, Secrets Manager, CloudWatch"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

# Chỉ backend được vào DB
resource "aws_vpc_security_group_egress_rule" "ecs_to_db" {
  count                        = local.ecs_count
  security_group_id            = aws_security_group.ecs["backend"].id
  referenced_security_group_id = aws_security_group.db.id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

resource "aws_vpc_security_group_ingress_rule" "db_from_ecs" {
  count                        = local.ecs_count
  security_group_id            = aws_security_group.db.id
  referenced_security_group_id = aws_security_group.ecs["backend"].id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

resource "aws_lb_target_group" "ecs" {
  for_each             = local.ecs_services
  name                 = "${local.prefix}-${each.value.short}"
  port                 = 8080
  protocol             = "HTTP"
  target_type          = "ip"
  vpc_id               = aws_vpc.this.id
  deregistration_delay = 30

  health_check {
    path                = each.value.health_path
    matcher             = "200"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
}

resource "aws_lb_listener_rule" "backend" {
  count        = local.ecs_count
  listener_arn = var.certificate_arn == null ? aws_lb_listener.http.arn : aws_lb_listener.https[0].arn
  priority     = 10

  condition {
    path_pattern {
      values = ["/api/*", "/actuator/health"]
    }
  }

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.ecs["backend"].arn
  }
}

# ---------- IAM ----------
data "aws_iam_policy_document" "assume_ecs_tasks" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

# Quyền để ECS kéo image, đọc mật khẩu DB, ghi log. Bản thân app không gọi AWS nên không có task role.
resource "aws_iam_role" "ecs_execution" {
  count              = local.ecs_count
  name_prefix        = "${local.prefix}-ecs-"
  assume_role_policy = data.aws_iam_policy_document.assume_ecs_tasks.json
}

resource "aws_iam_role_policy_attachment" "ecs_execution" {
  count      = local.ecs_count
  role       = aws_iam_role.ecs_execution[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

data "aws_iam_policy_document" "ecs_db_secret" {
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.db.arn]
  }
}

resource "aws_iam_role_policy" "ecs_db_secret" {
  count  = local.ecs_count
  name   = "db-secret"
  role   = aws_iam_role.ecs_execution[0].id
  policy = data.aws_iam_policy_document.ecs_db_secret.json
}

# ---------- ECS ----------
resource "aws_ecs_cluster" "this" {
  count = local.ecs_count
  name  = local.prefix
}

resource "aws_ecs_task_definition" "app" {
  for_each                 = local.ecs_services
  family                   = "${local.prefix}-${each.key}"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = each.value.size.cpu
  memory                   = each.value.size.memory
  execution_role_arn       = aws_iam_role.ecs_execution[0].arn
  skip_destroy             = true # giữ revision cũ để service đang chạy và rollback không bị mất

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([{
    name = each.key
    # Lần đầu ECR còn trống nên lấy image GHCR; workflow Deploy ECS thay bằng image ECR
    image        = "${var.image_repository}/${each.key}:${var.image_tag}"
    essential    = true
    portMappings = [{ containerPort = 8080, protocol = "tcp" }]
    environment  = each.value.environment
    secrets      = each.value.secrets
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-region        = var.region
        awslogs-group         = aws_cloudwatch_log_group.app.name
        awslogs-stream-prefix = "ecs"
      }
    }
  }])
}

resource "aws_ecs_service" "app" {
  for_each                          = local.ecs_services
  name                              = each.key
  cluster                           = aws_ecs_cluster.this[0].id
  task_definition                   = aws_ecs_task_definition.app[each.key].arn
  desired_count                     = each.value.size.min
  launch_type                       = "FARGATE"
  health_check_grace_period_seconds = each.value.grace
  force_new_deployment              = true
  triggers                          = each.value.triggers

  # Rolling: task mới healthy rồi mới bỏ task cũ; lỗi thì ECS tự quay về bản trước
  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200
  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  network_configuration {
    subnets         = [for s in aws_subnet.app : s.id]
    security_groups = [aws_security_group.ecs[each.key].id]
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.ecs[each.key].arn
    container_name   = each.key
    container_port   = 8080
  }

  # Workflow đổi task_definition, autoscaling đổi desired_count: apply không được kéo ngược lại
  lifecycle {
    ignore_changes = [task_definition, desired_count]
  }

  depends_on = [
    aws_lb_listener.http,
    aws_lb_listener.https,
    aws_lb_listener_rule.backend,
    aws_route.app_nat,
    aws_route_table_association.app,
    aws_iam_role_policy.ecs_db_secret,
    aws_iam_role_policy_attachment.ecs_execution,
    aws_secretsmanager_secret_version.db,
    aws_vpc_security_group_egress_rule.alb_to_ecs,
    aws_vpc_security_group_ingress_rule.ecs_from_alb,
    aws_vpc_security_group_egress_rule.ecs_https,
    aws_vpc_security_group_egress_rule.ecs_to_db,
    aws_vpc_security_group_ingress_rule.db_from_ecs,
  ]
}

resource "aws_appautoscaling_target" "ecs" {
  for_each           = local.ecs_services
  service_namespace  = "ecs"
  scalable_dimension = "ecs:service:DesiredCount"
  resource_id        = "service/${aws_ecs_cluster.this[0].name}/${aws_ecs_service.app[each.key].name}"
  min_capacity       = each.value.size.min
  max_capacity       = each.value.size.max
}

resource "aws_appautoscaling_policy" "ecs_cpu" {
  for_each           = aws_appautoscaling_target.ecs
  name               = "cpu"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = each.value.service_namespace
  scalable_dimension = each.value.scalable_dimension
  resource_id        = each.value.resource_id

  target_tracking_scaling_policy_configuration {
    target_value = var.cpu_target
    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
  }
}
