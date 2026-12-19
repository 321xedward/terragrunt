locals {
  account = read_terragrunt_config("${get_terragrunt_dir()}/account.hcl").locals
  env     = read_terragrunt_config("${get_terragrunt_dir()}/env.hcl").locals.env

  # La plantilla y sus units salen del mismo tag del catálogo.
  catalog     = "git::https://github.com/321xedward/terragrunt.git"
  catalog_ref = "units/v4.0.0"
}

# AZ IDs en lugar de nombres: el mapeo nombre -> AZ física cambia entre cuentas.
stack "us_east_1" {
  source = "${local.catalog}//stacks/base-env?ref=${local.catalog_ref}"
  path   = "us-east-1"

  values = {
    catalog_ref  = local.catalog_ref
    env          = local.env
    aws_region   = "us-east-1"
    region_short = "use1"
    azs          = ["use1-az1", "use1-az2"]
    vpc_cidr     = "10.20.0.0/16"
    state_bucket = local.account.state_buckets["us-east-1"]
  }
}

stack "us_west_2" {
  source = "${local.catalog}//stacks/base-env?ref=${local.catalog_ref}"
  path   = "us-west-2"

  values = {
    catalog_ref  = local.catalog_ref
    env          = local.env
    aws_region   = "us-west-2"
    region_short = "usw2"
    azs          = ["usw2-az1", "usw2-az2"]
    vpc_cidr     = "10.21.0.0/16"
    state_bucket = local.account.state_buckets["us-west-2"]
  }
}
