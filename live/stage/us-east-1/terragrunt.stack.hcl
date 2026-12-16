locals {
  env_vars    = read_terragrunt_config("${get_terragrunt_dir()}/../env.hcl")
  region_vars = read_terragrunt_config("${get_terragrunt_dir()}/region.hcl")

  env          = local.env_vars.locals.env
  region_short = local.region_vars.locals.region_short
  name_prefix  = "tglab-${local.env}-${local.region_short}"

  # Un /16 distinto por ambiente y región para que las VPC nunca se solapen.
  vpc_cidr = "10.${local.env_vars.locals.cidr_digit}${local.region_vars.locals.cidr_offset}.0.0/16"

  units_source = "git::https://github.com/321xedward/terragrunt.git//units"
  units_ref    = "units/v2.0.0"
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
    app_port    = 8080
    db_port     = 5432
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
