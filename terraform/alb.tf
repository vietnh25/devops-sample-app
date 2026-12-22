resource "aws_lb" "this" {
  name                       = local.prefix
  load_balancer_type         = "application"
  security_groups            = [aws_security_group.alb.id]
  subnets                    = [for s in aws_subnet.public : s.id]
  drop_invalid_header_fields = true
  enable_deletion_protection = var.deletion_protection

  # ALB public cần Internet Gateway đã gắn vào VPC
  depends_on = [aws_route.public_internet]
}

locals {
  # Đích mặc định của ALB: nginx trên EC2, hoặc service frontend trên Fargate (xem ecs.tf)
  default_target_group_arn = var.compute == "fargate" ? aws_lb_target_group.ecs["frontend"].arn : aws_lb_target_group.app.arn
}

resource "aws_lb_target_group" "app" {
  name                 = local.prefix
  port                 = 80
  protocol             = "HTTP"
  vpc_id               = aws_vpc.this.id
  deregistration_delay = 30

  # readiness không kiểm tra DB: DB lỗi thì app báo lỗi, chứ ASG không thay máy liên tục vô ích
  health_check {
    path                = "/actuator/health/readiness"
    matcher             = "200"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = var.certificate_arn == null ? "forward" : "redirect"
    target_group_arn = var.certificate_arn == null ? local.default_target_group_arn : null

    dynamic "redirect" {
      for_each = var.certificate_arn == null ? [] : [1]
      content {
        port        = "443"
        protocol    = "HTTPS"
        status_code = "HTTP_301"
      }
    }
  }
}

resource "aws_lb_listener" "https" {
  count             = var.certificate_arn == null ? 0 : 1
  load_balancer_arn = aws_lb.this.arn
  port              = 443
  protocol          = "HTTPS"
  certificate_arn   = var.certificate_arn
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"

  default_action {
    type             = "forward"
    target_group_arn = local.default_target_group_arn
  }
}
