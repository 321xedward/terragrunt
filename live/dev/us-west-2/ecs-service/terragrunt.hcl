include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "tfr:///terraform-aws-modules/ecs/aws//modules/service?version=7.9.0"
}

locals {
  # Off por defecto: un plan guardado con mocks aplicaría IDs falsos.
  allow_plan_mocks = get_env("TG_LAB_ALLOW_PLAN_MOCKS", "false") == "true"

  # Permite validar stacks cuyo bucket de state todavía no existe.
  offline = get_env("TG_LAB_OFFLINE", "false") == "true"

  # Comandos que no modifican infraestructura.
  always_mockable = ["init", "validate", "providers"]
  mockable        = local.allow_plan_mocks ? concat(local.always_mockable, ["plan"]) : local.always_mockable

  # Sin execution role no hay awslogs: la tarea solo puede jalar una imagen pública.
  task_execution_role_arn = try(values.task_execution_role_arn, "")
  logging                 = local.task_execution_role_arn != ""

  container_name = "hola"
}

dependency "ecs_cluster" {
  config_path  = values.ecs_cluster_path
  skip_outputs = local.offline

  mock_outputs = {
    arn = "arn:aws:ecs:us-east-1:000000000000:cluster/mock"
  }
  mock_outputs_allowed_terraform_commands = local.mockable
  mock_outputs_merge_strategy_with_state  = "no_merge"
}

dependency "vpc" {
  config_path  = values.vpc_path
  skip_outputs = local.offline

  mock_outputs = {
    public_subnets = ["subnet-00000000000000000", "subnet-11111111111111111"]
  }
  mock_outputs_allowed_terraform_commands = local.mockable
  mock_outputs_merge_strategy_with_state  = "no_merge"
}

dependency "sg_tiers" {
  config_path  = values.sg_tiers_path
  skip_outputs = local.offline

  mock_outputs = {
    app_sg_id = "sg-11111111111111111"
  }
  mock_outputs_allowed_terraform_commands = local.mockable
  mock_outputs_merge_strategy_with_state  = "no_merge"
}

dependency "alb" {
  config_path  = values.alb_path
  skip_outputs = local.offline

  mock_outputs = {
    target_groups = {
      hola = {
        arn = "arn:aws:elasticloadbalancing:us-east-1:000000000000:targetgroup/mock/0000000000000000"
      }
    }
  }
  mock_outputs_allowed_terraform_commands = local.mockable
  mock_outputs_merge_strategy_with_state  = "no_merge"
}

inputs = {
  name        = values.name
  cluster_arn = dependency.ecs_cluster.outputs.arn

  # El rol de despliegue no puede crear IAM; los SG vienen de sg-tiers.
  create_iam_role                = false
  create_task_exec_iam_role      = false
  create_task_exec_policy        = false
  create_tasks_iam_role          = false
  create_infrastructure_iam_role = false
  create_security_group          = false
  enable_autoscaling             = false
  enable_execute_command         = false

  task_exec_iam_role_arn = local.logging ? local.task_execution_role_arn : null

  launch_type   = "FARGATE"
  cpu           = 256
  memory        = 512
  desired_count = 1

  deployment_circuit_breaker = {
    enable   = true
    rollback = true
  }
  health_check_grace_period_seconds = 60

  subnet_ids         = dependency.vpc.outputs.public_subnets
  security_group_ids = [dependency.sg_tiers.outputs.app_sg_id]

  # Sin NAT: la IP pública es el único camino para jalar la imagen.
  assign_public_ip = true

  load_balancer = {
    service = {
      target_group_arn = dependency.alb.outputs.target_groups["hola"].arn
      container_name   = local.container_name
      container_port   = values.app_port
    }
  }

  container_definitions = {
    (local.container_name) = {
      image     = values.app_image
      essential = true

      portMappings = [
        {
          name          = "http"
          containerPort = values.app_port
          protocol      = "tcp"
        }
      ]

      environment = [
        { name = "APP_ENV", value = values.app_env },
        { name = "APP_MARKET", value = values.app_market },
        { name = "APP_MARKET_LABEL", value = values.app_market_label },
        { name = "TIP_ENABLED", value = tostring(values.tip_enabled) },
        { name = "AWS_REGION", value = values.aws_region },
        { name = "PORT", value = tostring(values.app_port) },
      ]

      enable_cloudwatch_logging              = local.logging
      create_cloudwatch_log_group            = local.logging
      cloudwatch_log_group_name              = "/ecs/${values.name}"
      cloudwatch_log_group_retention_in_days = 7
    }
  }
}
