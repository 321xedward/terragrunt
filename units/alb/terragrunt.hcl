include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "tfr:///terraform-aws-modules/alb/aws?version=10.5.1"
}

locals {
  # Off por defecto: un plan guardado con mocks aplicaría IDs falsos.
  allow_plan_mocks = get_env("TG_LAB_ALLOW_PLAN_MOCKS", "false") == "true"

  # Permite validar stacks cuyo bucket de state todavía no existe.
  offline = get_env("TG_LAB_OFFLINE", "false") == "true"

  # Comandos que no modifican infraestructura.
  always_mockable = ["init", "validate", "providers"]
  mockable        = local.allow_plan_mocks ? concat(local.always_mockable, ["plan"]) : local.always_mockable

  # La remediación de la organización activa access logs en todo ALB nuevo; se adoptan para no generar drift.
  # Sin bucket no se pasa el input y el módulo queda en su default.
  access_logs_bucket = try(values.access_logs_bucket, null)
  access_logs_inputs = local.access_logs_bucket == null ? {} : {
    access_logs = {
      bucket  = local.access_logs_bucket
      enabled = true
    }
  }
}

dependency "vpc" {
  config_path  = values.vpc_path
  skip_outputs = local.offline

  mock_outputs = {
    vpc_id          = "vpc-00000000000000000"
    private_subnets = ["subnet-00000000000000000", "subnet-11111111111111111"]
  }
  mock_outputs_allowed_terraform_commands = local.mockable
  mock_outputs_merge_strategy_with_state  = "no_merge"
}

dependency "sg_tiers" {
  config_path  = values.sg_tiers_path
  skip_outputs = local.offline

  mock_outputs = {
    alb_sg_id = "sg-00000000000000000"
  }
  mock_outputs_allowed_terraform_commands = local.mockable
  mock_outputs_merge_strategy_with_state  = "no_merge"
}

inputs = merge({
  name               = values.name
  load_balancer_type = "application"
  vpc_id             = dependency.vpc.outputs.vpc_id

  # Solo se alcanza desde la VPC; las subredes privadas no tienen ruta a internet.
  internal = true
  subnets  = dependency.vpc.outputs.private_subnets

  # El SG viene de sg-tiers.
  create_security_group = false
  security_groups       = [dependency.sg_tiers.outputs.alb_sg_id]

  # El default del módulo es true y bloquearía el destroy del laboratorio.
  enable_deletion_protection = false

  target_groups = {
    hola = {
      name        = values.target_group_name
      target_type = "ip"
      protocol    = "HTTP"
      port        = values.app_port

      # ECS registra las IPs de las tareas.
      create_attachment = false

      health_check = {
        enabled  = true
        path     = "/health"
        matcher  = "200"
        protocol = "HTTP"
        port     = "traffic-port"
      }
    }
  }

  listeners = {
    http = {
      port     = 80
      protocol = "HTTP"
      forward = {
        target_group_key = "hola"
      }
    }
  }
}, local.access_logs_inputs)
