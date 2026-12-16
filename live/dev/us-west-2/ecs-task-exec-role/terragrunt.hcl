# Sin dependencias: los ARNs salen de la convención de nombres, igual que la imagen en ecs-service.

include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "git::https://github.com/321xedward/terragrunt.git//modules/ecs-task-exec-role?ref=modules/ecs-task-exec-role/v1.0.0"
}

locals {
  account_id = read_terragrunt_config(find_in_parent_folders("account.hcl")).locals.account_id

  # El admin solo permite crear roles tglab-* con esta boundary.
  permissions_boundary_arn = "arn:aws:iam::${local.account_id}:policy/tglab-permissions-boundary"
}

inputs = {
  name                     = values.name
  permissions_boundary_arn = local.permissions_boundary_arn

  # Solo el repo de la región del rol: la réplica existe en cada región.
  ecr_repository_arns = ["arn:aws:ecr:${values.aws_region}:${local.account_id}:repository/${values.app_repository}"]
  log_group_arns      = ["arn:aws:logs:${values.aws_region}:${local.account_id}:log-group:/ecs/${values.service_name}"]
}
