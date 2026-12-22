terraform {
  # >= 1.11 để dùng thuộc tính write-only (mật khẩu DB không nằm trong state)
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.9"
    }
  }

  # Bucket/region truyền lúc init: terraform init -backend-config=backend.hcl (xem README)
  backend "s3" {
    key          = "devops-sample-app/terraform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = var.name
      Environment = var.environment
      ManagedBy   = "terraform"
    }
  }
}
