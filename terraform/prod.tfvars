# Production: chịu được mất một AZ
environment              = "prod"
nat_per_az               = true
asg_min_size             = 2
asg_max_size             = 6
db_instance_class        = "db.t4g.medium"
db_multi_az              = true
db_backup_retention_days = 14
deletion_protection      = true
# certificate_arn        = "arn:aws:acm:ap-southeast-1:<account>:certificate/<id>"
