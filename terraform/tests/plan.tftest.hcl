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
