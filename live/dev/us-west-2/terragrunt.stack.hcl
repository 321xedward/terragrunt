locals {
  account_vars = read_terragrunt_config("${get_terragrunt_dir()}/../account.hcl")
  env_vars     = read_terragrunt_config("${get_terragrunt_dir()}/../env.hcl")
  region_vars  = read_terragrunt_config("${get_terragrunt_dir()}/region.hcl")

  env          = local.env_vars.locals.env
  region_short = local.region_vars.locals.region_short
  name_prefix  = "tglab-${local.env}-${local.region_short}"

  # Un /16 distinto por ambiente y región para que las VPC nunca se solapen.
  vpc_cidr = "10.${local.env_vars.locals.cidr_digit}${local.region_vars.locals.cidr_offset}.0.0/16"

  units_source = "git::https://github.com/321xedward/terragrunt.git//units"
  units_ref    = "units/v3.3.0"

  app_port = 8080
}

unit "vpc" {
  source                  = "${local.units_source}/vpc?ref=${local.units_ref}"
  path                    = "vpc"
  no_dot_terragrunt_stack = true

  values = {
    name = "${local.name_prefix}-vpc"
    cidr = local.vpc_cidr
    azs  = local.region_vars.locals.azs

    public_subnets  = [cidrsubnet(local.vpc_cidr, 8, 0), cidrsubnet(local.vpc_cidr, 8, 1)]
    private_subnets = [cidrsubnet(local.vpc_cidr, 4, 1), cidrsubnet(local.vpc_cidr, 4, 2)]
  }
}

unit "sg_tiers" {
  source                  = "${local.units_source}/sg-tiers?ref=${local.units_ref}"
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
  source                  = "${local.units_source}/vpc-endpoints?ref=${local.units_ref}"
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
  source                  = "${local.units_source}/ecs-cluster?ref=${local.units_ref}"
  path                    = "ecs-cluster"
  no_dot_terragrunt_stack = true

  values = {
    name = "${local.name_prefix}-ecs"
  }
}

unit "alb" {
  source                  = "${local.units_source}/alb?ref=${local.units_ref}"
  path                    = "alb"
  no_dot_terragrunt_stack = true

  values = {
    name               = "${local.name_prefix}-alb"
    target_group_name  = "${local.name_prefix}-hola"
    access_logs_bucket = "${local.account_vars.locals.elb_access_logs_bucket_prefix}-${local.region_vars.locals.aws_region}"
    app_port           = local.app_port
    vpc_path           = "../vpc"
    sg_tiers_path      = "../sg-tiers"
  }
}

unit "ecs_task_exec_role" {
  source                  = "${local.units_source}/ecs-task-exec-role?ref=${local.units_ref}"
  path                    = "ecs-task-exec-role"
  no_dot_terragrunt_stack = true

  # IAM es global: el nombre lleva la región para que los roles no choquen.
  values = {
    name           = "${local.name_prefix}-hola-exec"
    service_name   = "${local.name_prefix}-hola"
    app_repository = "tglab-hola"
    aws_region     = local.region_vars.locals.aws_region
  }
}

unit "ecs_service" {
  source                  = "${local.units_source}/ecs-service?ref=${local.units_ref}"
  path                    = "ecs-service"
  no_dot_terragrunt_stack = true

  values = {
    name     = "${local.name_prefix}-hola"
    app_port = local.app_port

    app_env          = local.env
    aws_region       = local.region_vars.locals.aws_region
    app_market       = local.region_vars.locals.app_market
    app_market_label = local.region_vars.locals.app_market_label
    tip_enabled      = local.region_vars.locals.tip_enabled

    ecs_cluster_path        = "../ecs-cluster"
    vpc_path                = "../vpc"
    sg_tiers_path           = "../sg-tiers"
    alb_path                = "../alb"
    ecs_task_exec_role_path = "../ecs-task-exec-role"
    vpc_endpoints_path      = "../vpc-endpoints"

    private_networking = true
  }
}
