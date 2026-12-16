locals {
  units_source = "git::https://github.com/321xedward/terragrunt.git//units"
  units_ref    = "units/v3.1.0"
}

unit "ecr" {
  source                  = "${local.units_source}/ecr?ref=${local.units_ref}"
  path                    = "ecr"
  no_dot_terragrunt_stack = true

  values = {
    repository_name = "tglab-hola"
    keep_images     = 10

    # Destino de la replicación: el repo se declara para fijar mutabilidad y lifecycle.
    replication_regions = []
    replication_prefix  = "tglab-"
  }
}
