# Lab/dev: rẻ nhất mà vẫn đủ ALB + ECS Fargate + RDS (asg_* chỉ dùng khi compute = "ec2"), xoá được bằng terraform destroy
environment         = "dev"
compute             = "fargate"
fargate_backend     = { cpu = 512, memory = 1024, min = 1, max = 2 }
fargate_frontend    = { cpu = 256, memory = 512, min = 1, max = 2 }
asg_min_size        = 1
asg_max_size        = 2
deletion_protection = false
