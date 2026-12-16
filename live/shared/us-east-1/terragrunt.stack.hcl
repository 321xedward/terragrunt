locals {
  units_source = "git::https://github.com/321xedward/terragrunt.git//units"
  units_ref    = "units/v3.2.0"
}

unit "ecr" {
  source                  = "${local.units_source}/ecr?ref=${local.units_ref}"
  path                    = "ecr"
  no_dot_terragrunt_stack = true

  values = {
    repository_name = "tglab-hola"
    keep_images     = 10

    # Origen: aquí se hace push y desde aquí se replica.
    replication_regions = ["us-west-2"]
    replication_prefix  = "tglab-"
  }
}
