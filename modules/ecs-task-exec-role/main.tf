data "aws_region" "current" {}

data "aws_partition" "current" {}

locals {
  # La boundary vive en la cuenta del rol.
  account_id = split(":", var.permissions_boundary_arn)[4]
}

data "aws_iam_policy_document" "trust" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }

    # Evita que otra cuenta use el servicio ECS para asumir el rol.
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${data.aws_partition.current.partition}:ecs:${data.aws_region.current.region}:${local.account_id}:*"]
    }
  }
}

data "aws_iam_policy_document" "this" {
  # GetAuthorizationToken no admite permisos a nivel de recurso.
  statement {
    sid       = "EcrAuth"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid       = "EcrPull"
    actions   = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
    resources = var.ecr_repository_arns
  }

  dynamic "statement" {
    for_each = length(var.log_group_arns) > 0 ? [1] : []

    content {
      sid       = "Logs"
      actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
      resources = [for a in var.log_group_arns : "${a}:*"]
    }
  }
}

resource "aws_iam_role" "this" {
  name                 = var.name
  description          = "Execution role de ECS: baja la imagen y escribe logs."
  assume_role_policy   = data.aws_iam_policy_document.trust.json
  permissions_boundary = var.permissions_boundary_arn

  tags = var.tags
}

# Inline y sin attachments: el rol no depende de políticas que alguien más pueda cambiar.
resource "aws_iam_role_policy" "this" {
  name   = "${var.name}-pull"
  role   = aws_iam_role.this.id
  policy = data.aws_iam_policy_document.this.json
}
