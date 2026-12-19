# Red y cluster de un ambiente sin la app en una región; live/<env>/terragrunt.stack.hcl la instancia una vez por región.
locals {
  units_source = "git::https://github.com/321xedward/terragrunt.git//units"
  name_prefix  = "tglab-${values.env}-${values.region_short}"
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
    app_port    = 8080
    db_port     = 5432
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
