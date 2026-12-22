# Lab/dev: rẻ nhất mà vẫn đủ ALB + ASG + RDS, xoá được bằng terraform destroy
environment         = "dev"
asg_min_size        = 1
asg_max_size        = 2
deletion_protection = false
