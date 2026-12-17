include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "tfr:///terraform-aws-modules/vpc/aws//modules/vpc-endpoints?version=6.9.0"
}

locals {
  # Off por defecto: un plan guardado con mocks aplicaría IDs falsos.
  allow_plan_mocks = get_env("TG_LAB_ALLOW_PLAN_MOCKS", "false") == "true"

  # Permite validar stacks cuyo bucket de state todavía no existe.
  offline = get_env("TG_LAB_OFFLINE", "false") == "true"

  # Comandos que no modifican infraestructura.
  always_mockable = ["init", "validate", "providers"]
  mockable        = local.allow_plan_mocks ? concat(local.always_mockable, ["plan"]) : local.always_mockable

  # Los interface endpoints cobran por AZ: la PoC usa las primeras N subredes privadas.
  interface_az_count = try(values.interface_az_count, 1)
}

dependency "vpc" {
  config_path  = values.vpc_path
  skip_outputs = local.offline

  mock_outputs = {
    vpc_id                  = "vpc-00000000000000000"
    private_subnets         = ["subnet-00000000000000000", "subnet-11111111111111111"]
    private_route_table_ids = ["rtb-00000000000000000", "rtb-11111111111111111"]
  }
  mock_outputs_allowed_terraform_commands = local.mockable
  mock_outputs_merge_strategy_with_state  = "no_merge"
}

dependency "sg_tiers" {
  config_path  = values.sg_tiers_path
  skip_outputs = local.offline

  mock_outputs = {
    endpoints_sg_id = "sg-22222222222222222"
  }
  mock_outputs_allowed_terraform_commands = local.mockable
  mock_outputs_merge_strategy_with_state  = "no_merge"
}

inputs = {
  vpc_id = dependency.vpc.outputs.vpc_id

  # El SG viene de sg-tiers: el del módulo usa aws_security_group_rule.
  create_security_group = false
  security_group_ids    = [dependency.sg_tiers.outputs.endpoints_sg_id]
  subnet_ids            = slice(dependency.vpc.outputs.private_subnets, 0, local.interface_az_count)

  # Lo mínimo para que Fargate baje la imagen de ECR y envíe logs sin salida a internet.
  endpoints = {
    s3 = {
      service         = "s3"
      service_type    = "Gateway"
      route_table_ids = dependency.vpc.outputs.private_route_table_ids
      tags            = { Name = "${values.name_prefix}-vpce-s3" }
    }
    ecr_api = {
      service             = "ecr.api"
      private_dns_enabled = true
      tags                = { Name = "${values.name_prefix}-vpce-ecr-api" }
    }
    ecr_dkr = {
      service             = "ecr.dkr"
      private_dns_enabled = true
      tags                = { Name = "${values.name_prefix}-vpce-ecr-dkr" }
    }
    logs = {
      service             = "logs"
      private_dns_enabled = true
      tags                = { Name = "${values.name_prefix}-vpce-logs" }
    }
  }
}
