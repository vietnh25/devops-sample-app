# Chạy: terraform test (không cần tài khoản AWS, provider được giả lập)
mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = {
      names = ["ap-southeast-1a", "ap-southeast-1b", "ap-southeast-1c"]
    }
  }
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
}

mock_provider "random" {}

variables {
  image_tag = "927b77d23c33"
}

run "mac_dinh_chi_http" {
  command = plan

  assert {
    condition     = length(aws_lb_listener.https) == 0 && aws_lb_listener.http.default_action[0].type == "forward"
    error_message = "Không có chứng chỉ thì chỉ có listener HTTP forward."
  }
  assert {
    condition     = !aws_db_instance.this.publicly_accessible && aws_db_instance.this.storage_encrypted
    error_message = "RDS phải nằm trong mạng riêng và mã hoá."
  }
  assert {
    condition     = length(aws_nat_gateway.this) == 1 && length(aws_subnet.db) == 2
    error_message = "Mặc định dùng 1 NAT và 2 subnet DB."
  }
}

run "co_chung_chi_thi_bat_https" {
  command = plan

  variables {
    certificate_arn = "arn:aws:acm:ap-southeast-1:123456789012:certificate/00000000-0000-0000-0000-000000000000"
  }

  assert {
    condition     = length(aws_lb_listener.https) == 1 && aws_lb_listener.http.default_action[0].type == "redirect"
    error_message = "Có chứng chỉ thì bật HTTPS và chuyển hướng HTTP."
  }
}

run "nat_moi_az" {
  command = plan

  variables {
    nat_per_az = true
    az_count   = 3
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 3
    error_message = "nat_per_az phải tạo NAT cho từng AZ."
  }
}

run "chan_tag_khong_co_dinh" {
  command = plan

  variables {
    image_tag = "latest"
  }

  expect_failures = [var.image_tag]
}

run "mac_dinh_chay_ec2" {
  command = plan

  assert {
    condition     = length(aws_ecs_service.app) == 0 && aws_autoscaling_group.app.min_size == 2
    error_message = "Mặc định chạy trên ASG, không tạo gì cho ECS."
  }
}

run "fargate" {
  # apply trên provider giả lập để kiểm tra được cả giá trị chỉ biết sau khi tạo
  command = apply

  variables {
    compute = "fargate"
  }

  override_resource {
    target = aws_lb_target_group.ecs
    values = { arn = "arn:aws:elasticloadbalancing:ap-southeast-1:123456789012:targetgroup/ecs/0000000000000000" }
  }
  override_resource {
    target = aws_lb.this
    values = { arn = "arn:aws:elasticloadbalancing:ap-southeast-1:123456789012:loadbalancer/app/t/0000000000000000" }
  }
  override_resource {
    target = aws_lb_listener.http
    values = { arn = "arn:aws:elasticloadbalancing:ap-southeast-1:123456789012:listener/app/t/0000000000000000/0000000000000000" }
  }
  override_resource {
    target = aws_iam_role.ecs_execution
    values = { arn = "arn:aws:iam::123456789012:role/exec" }
  }
  override_resource {
    target = aws_iam_openid_connect_provider.github
    values = { arn = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com" }
  }
  override_resource {
    target = aws_launch_template.app
    values = { id = "lt-00000000000000000" }
  }
  override_resource {
    target = aws_iam_instance_profile.app
    values = { arn = "arn:aws:iam::123456789012:instance-profile/app" }
  }

  assert {
    condition     = length(aws_ecs_service.app) == 2 && aws_autoscaling_group.app.max_size == 0
    error_message = "Fargate chạy 2 service và không giữ EC2 nào."
  }
  assert {
    condition     = aws_lb_listener.http.default_action[0].target_group_arn == aws_lb_target_group.ecs["frontend"].arn
    error_message = "ALB phải chuyển mặc định sang frontend trên Fargate."
  }
  assert {
    condition     = alltrue([for r in aws_ecr_repository.app : r.image_tag_mutability == "IMMUTABLE"])
    error_message = "Tag ECR phải bất biến."
  }
  assert {
    condition     = !strcontains(aws_ecs_task_definition.app["frontend"].container_definitions, "SPRING_DATASOURCE")
    error_message = "Frontend không được nhận thông tin DB."
  }
  assert {
    condition = anytrue([
      for c in data.aws_iam_policy_document.assume_github[0].statement[0].condition :
      endswith(c.variable, ":sub") && c.test == "StringEquals" && one(c.values) == "repo:vietnh25@48313429/devops-sample-app@1491977946:environment:aws-dev"
    ])
    error_message = "Role deploy chỉ tin đúng repo và environment."
  }
}
