# GitHub Actions deploy bằng OIDC: token ngắn hạn, không lưu access key AWS trong GitHub
locals {
  github_oidc_host = "token.actions.githubusercontent.com"
  github_oidc_arn = one(concat(
    aws_iam_openid_connect_provider.github[*].arn,
    data.aws_iam_openid_connect_provider.github[*].arn,
  ))
}

# Mỗi tài khoản AWS chỉ có một provider cho GitHub
resource "aws_iam_openid_connect_provider" "github" {
  count          = var.compute == "fargate" && var.create_github_oidc_provider ? 1 : 0
  url            = "https://${local.github_oidc_host}"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_openid_connect_provider" "github" {
  count = var.compute == "fargate" && !var.create_github_oidc_provider ? 1 : 0
  url   = "https://${local.github_oidc_host}"
}

data "aws_iam_policy_document" "assume_github" {
  count = local.ecs_count
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.github_oidc_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
    # Chỉ job chạy trong environment aws-<env> của đúng repo này
    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc_host}:sub"
      values   = ["${var.github_subject}:environment:aws-${var.environment}"]
    }
  }
}

data "aws_iam_policy_document" "github_deploy" {
  count = local.ecs_count
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    sid = "EcrPush"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:CompleteLayerUpload",
      "ecr:DescribeImages",
      "ecr:GetDownloadUrlForLayer",
      "ecr:InitiateLayerUpload",
      "ecr:PutImage",
      "ecr:UploadLayerPart",
    ]
    resources = [for r in aws_ecr_repository.app : r.arn]
  }
  # AWS không cho giới hạn DescribeTaskDefinition theo tài nguyên
  statement {
    sid       = "ReadTaskDefinition"
    actions   = ["ecs:DescribeTaskDefinition"]
    resources = ["*"]
  }
  statement {
    sid       = "RegisterTaskDefinition"
    actions   = ["ecs:RegisterTaskDefinition"]
    resources = [for t in aws_ecs_task_definition.app : "${t.arn_without_revision}:*"]
  }
  statement {
    sid       = "UpdateService"
    actions   = ["ecs:DescribeServices", "ecs:UpdateService"]
    resources = [for s in aws_ecs_service.app : s.arn]
  }
  statement {
    sid       = "PassExecutionRole"
    actions   = ["iam:PassRole"]
    resources = [aws_iam_role.ecs_execution[0].arn]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "github_deploy" {
  count              = local.ecs_count
  name               = "${local.prefix}-github-deploy"
  assume_role_policy = data.aws_iam_policy_document.assume_github[0].json
}

resource "aws_iam_role_policy" "github_deploy" {
  count  = local.ecs_count
  name   = "deploy-ecs"
  role   = aws_iam_role.github_deploy[0].id
  policy = data.aws_iam_policy_document.github_deploy[0].json
}
