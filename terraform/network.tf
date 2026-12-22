data "aws_availability_zones" "available" {
  state = "available"

  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

locals {
  prefix = "${var.name}-${var.environment}"
  azs    = slice(data.aws_availability_zones.available.names, 0, var.az_count)

  # key = số thứ tự AZ, để tên và CIDR subnet ổn định
  az_map = { for i, az in local.azs : tostring(i) => az }
  nats   = var.nat_per_az ? local.az_map : { "0" = local.azs[0] }
}

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = local.prefix }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = local.prefix }
}

# 3 lớp subnet /24: public (ALB, NAT) → app (EC2) → db (RDS, không có đường ra Internet)
resource "aws_subnet" "public" {
  for_each          = local.az_map
  vpc_id            = aws_vpc.this.id
  availability_zone = each.value
  cidr_block        = cidrsubnet(var.vpc_cidr, 8, tonumber(each.key))
  tags              = { Name = "${local.prefix}-public-${each.value}" }
}

resource "aws_subnet" "app" {
  for_each          = local.az_map
  vpc_id            = aws_vpc.this.id
  availability_zone = each.value
  cidr_block        = cidrsubnet(var.vpc_cidr, 8, 10 + tonumber(each.key))
  tags              = { Name = "${local.prefix}-app-${each.value}" }
}

resource "aws_subnet" "db" {
  for_each          = local.az_map
  vpc_id            = aws_vpc.this.id
  availability_zone = each.value
  cidr_block        = cidrsubnet(var.vpc_cidr, 8, 20 + tonumber(each.key))
  tags              = { Name = "${local.prefix}-db-${each.value}" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${local.prefix}-public" }
}

resource "aws_route" "public_internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route_table_association" "public" {
  for_each       = aws_subnet.public
  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}

# EC2 cần ra Internet để cài Docker, kéo image từ GHCR và gọi Secrets Manager/CloudWatch/SSM
resource "aws_eip" "nat" {
  for_each   = local.nats
  domain     = "vpc"
  tags       = { Name = "${local.prefix}-nat-${each.value}" }
  depends_on = [aws_internet_gateway.this]
}

resource "aws_nat_gateway" "this" {
  for_each      = local.nats
  allocation_id = aws_eip.nat[each.key].id
  subnet_id     = aws_subnet.public[each.key].id
  tags          = { Name = "${local.prefix}-${each.value}" }
  depends_on    = [aws_route.public_internet]
}

resource "aws_route_table" "app" {
  for_each = local.az_map
  vpc_id   = aws_vpc.this.id
  tags     = { Name = "${local.prefix}-app-${each.value}" }
}

resource "aws_route" "app_nat" {
  for_each               = local.az_map
  route_table_id         = aws_route_table.app[each.key].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.this[var.nat_per_az ? each.key : "0"].id
}

resource "aws_route_table_association" "app" {
  for_each       = aws_subnet.app
  subnet_id      = each.value.id
  route_table_id = aws_route_table.app[each.key].id
}

# Không có route mặc định: DB không ra được Internet
resource "aws_route_table" "db" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${local.prefix}-db" }
}

resource "aws_route_table_association" "db" {
  for_each       = aws_subnet.db
  subnet_id      = each.value.id
  route_table_id = aws_route_table.db.id
}
