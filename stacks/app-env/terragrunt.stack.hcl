# Un ambiente con la app en una región; live/<env>/terragrunt.stack.hcl la instancia una vez por región.
locals {
  units_source = "git::https://github.com/321xedward/terragrunt.git//units"
  name_prefix  = "tglab-${values.env}-${values.region_short}"
  app_port     = 8080
}

unit "vpc" {
  source                  = "${local.units_source}/vpc?ref=${values.catalog_ref}"
  path                    = "vpc"
  no_dot_terragrunt_stack = true

  values = {
    name = "${local.name_prefix}-vpc"
    cidr = values.vpc_cidr
    azs  = values.azs

    public_subnets  = [cidrsubnet(values.vpc_cidr, 8, 0), cidrsubnet(values.vpc_cidr, 8, 1)]
    private_subnets = [cidrsubnet(values.vpc_cidr, 4, 1), cidrsubnet(values.vpc_cidr, 4, 2)]
  }
}

unit "sg_tiers" {
  source                  = "${local.units_source}/sg-tiers?ref=${values.catalog_ref}"
  path                    = "sg-tiers"
  no_dot_terragrunt_stack = true

  values = {
    name_prefix = local.name_prefix
    vpc_path    = "../vpc"
    app_port    = local.app_port
    db_port     = 5432

    # Las tareas salen solo por VPC endpoints; sin egress a internet.
    vpc_endpoints       = true
    app_internet_egress = false
  }
}

unit "vpc_endpoints" {
  source                  = "${local.units_source}/vpc-endpoints?ref=${values.catalog_ref}"
  path                    = "vpc-endpoints"
  no_dot_terragrunt_stack = true

  values = {
    name_prefix        = local.name_prefix
    vpc_path           = "../vpc"
    sg_tiers_path      = "../sg-tiers"
    interface_az_count = 1
  }
}

unit "ecs_cluster" {
  source                  = "${local.units_source}/ecs-cluster?ref=${values.catalog_ref}"
  path                    = "ecs-cluster"
  no_dot_terragrunt_stack = true

  values = {
    name = "${local.name_prefix}-ecs"
  }
}

unit "alb" {
  source                  = "${local.units_source}/alb?ref=${values.catalog_ref}"
  path                    = "alb"
  no_dot_terragrunt_stack = true

  values = {
    name               = "${local.name_prefix}-alb"
    target_group_name  = "${local.name_prefix}-hola"
    access_logs_bucket = values.alb_access_logs_bucket
    app_port           = local.app_port
    vpc_path           = "../vpc"
    sg_tiers_path      = "../sg-tiers"
  }
}

unit "ecs_task_exec_role" {
  source                  = "${local.units_source}/ecs-task-exec-role?ref=${values.catalog_ref}"
  path                    = "ecs-task-exec-role"
  no_dot_terragrunt_stack = true

  # IAM es global: el nombre lleva la región para que los roles no choquen.
  values = {
    name           = "${local.name_prefix}-hola-exec"
    service_name   = "${local.name_prefix}-hola"
    app_repository = "tglab-hola"
    aws_region     = values.aws_region
  }
}

unit "ecs_service" {
  source                  = "${local.units_source}/ecs-service?ref=${values.catalog_ref}"
  path                    = "ecs-service"
  no_dot_terragrunt_stack = true

  values = {
    name     = "${local.name_prefix}-hola"
    app_port = local.app_port

    app_env          = values.env
    aws_region       = values.aws_region
    app_market       = values.app_market
    app_market_label = values.app_market_label
    tip_enabled      = values.tip_enabled

    ecs_cluster_path        = "../ecs-cluster"
    vpc_path                = "../vpc"
    sg_tiers_path           = "../sg-tiers"
    alb_path                = "../alb"
    ecs_task_exec_role_path = "../ecs-task-exec-role"
    vpc_endpoints_path      = "../vpc-endpoints"

    private_networking = true
  }
}
