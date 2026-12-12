# Sin dependency de vpc: un cluster Fargate no recibe VPC ni subredes.

include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "tfr:///terraform-aws-modules/ecs/aws//modules/cluster?version=7.9.0"
}

inputs = {
  name = values.name

  # El rol de despliegue no tiene IAM, KMS ni CloudWatch Logs: todo lo que el módulo
  # crearía por defecto con esos servicios queda apagado. Los SG vienen de sg-tiers.
  create_cloudwatch_log_group      = false
  create_task_exec_iam_role        = false
  create_infrastructure_iam_role   = false
  create_node_iam_instance_profile = false
  create_security_group            = false

  setting = [
    {
      name  = "containerInsights"
      value = "disabled"
    }
  ]

  # Sin log_configuration: el default apunta al log group que el módulo ya no crea.
  configuration = {
    execute_command_configuration = {
      logging = "DEFAULT"
    }
  }

  cluster_capacity_providers = ["FARGATE", "FARGATE_SPOT"]
  default_capacity_provider_strategy = {
    FARGATE = {
      base   = 1
      weight = 1
    }
    FARGATE_SPOT = {
      weight = 1
    }
  }
}
