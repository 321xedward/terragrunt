include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "git::https://github.com/321xedward/terragrunt.git//modules/sg-tiers?ref=modules/sg-tiers/v2.0.0"
}

locals {
  # Off por defecto: un plan guardado con mocks aplicaría un vpc_id falso.
  allow_plan_mocks = get_env("TG_LAB_ALLOW_PLAN_MOCKS", "false") == "true"

  # Permite validar stacks cuyo bucket de state todavía no existe.
  offline = get_env("TG_LAB_OFFLINE", "false") == "true"

  # Comandos que no modifican infraestructura.
  always_mockable = ["init", "validate", "providers"]

  # Las IPs llegan por variable de pipeline (el repo es público); sin ella el ALB queda cerrado.
  alb_cidrs_raw = get_env("TG_LAB_ALB_ALLOWED_CIDRS", "none")
  alb_cidrs     = local.alb_cidrs_raw == "none" ? [] : split(",", local.alb_cidrs_raw)
}

dependency "vpc" {
  config_path  = values.vpc_path
  skip_outputs = local.offline

  mock_outputs = {
    vpc_id = "vpc-00000000000000000"
  }
  mock_outputs_allowed_terraform_commands = local.allow_plan_mocks ? concat(local.always_mockable, ["plan"]) : local.always_mockable
  mock_outputs_merge_strategy_with_state  = "no_merge"
}

inputs = {
  name_prefix = values.name_prefix
  vpc_id      = dependency.vpc.outputs.vpc_id
  app_port    = values.app_port
  db_port     = values.db_port

  alb_ingress_cidrs_ipv4 = local.alb_cidrs
}
