# Sin dependencias: el repo y la replicación son del registro, no de un ambiente.

include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "tfr:///terraform-aws-modules/ecr/aws?version=3.2.1"
}

locals {
  account_id = read_terragrunt_config(find_in_parent_folders("account.hcl")).locals.account_id

  # La replicación no copia lifecycle ni mutabilidad: cada región declara su propio repo.
  replication_regions = try(values.replication_regions, [])
}

inputs = {
  repository_name                 = values.repository_name
  repository_image_tag_mutability = "IMMUTABLE"
  repository_image_scan_on_push   = true
  repository_force_delete         = false

  # Misma cuenta: el acceso va por IAM y la policy por defecto solo repetiría a la root.
  create_repository_policy = false
  attach_repository_policy = false

  create_lifecycle_policy = true
  repository_lifecycle_policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Conservar las últimas ${values.keep_images} imágenes"
        selection = {
          tagStatus   = "any"
          countType   = "imageCountMoreThan"
          countNumber = values.keep_images
        }
        action = {
          type = "expire"
        }
      }
    ]
  })

  # La configuración de replicación es única por registro; solo la región origen la declara.
  create_registry_replication_configuration = length(local.replication_regions) > 0
  registry_replication_rules = length(local.replication_regions) > 0 ? [
    {
      destinations = [for r in local.replication_regions : { region = r, registry_id = local.account_id }]
      repository_filters = [
        {
          filter      = values.replication_prefix
          filter_type = "PREFIX_MATCH"
        }
      ]
    }
  ] : null

  manage_registry_scanning_configuration = false
  create_registry_policy                 = false
}
