locals {
  account_vars = read_terragrunt_config(find_in_parent_folders("account.hcl"))
  env_vars     = read_terragrunt_config(find_in_parent_folders("env.hcl"))
  region_vars  = read_terragrunt_config(find_in_parent_folders("region.hcl"))

  account_id      = local.account_vars.locals.account_id
  deploy_role_arn = local.account_vars.locals.deploy_role_arn
  env             = local.env_vars.locals.env
  aws_region      = local.region_vars.locals.aws_region
  region_short    = local.region_vars.locals.region_short
  state_bucket    = local.region_vars.locals.state_bucket

  unit_name   = basename(get_terragrunt_dir())
  name_prefix = "tglab-${local.env}-${local.region_short}"

  terraform_version     = "1.17.3"
  aws_provider_version  = "6.75.0"
  time_provider_version = "0.14.2"

  # Key explícita: no depende de dónde genere Terragrunt la unit.
  state_key = "terragrunt-lab/${local.env}/${local.aws_region}/${local.unit_name}/terraform.tfstate"

  default_tags = {
    Project     = "terragrunt-lab"
    Environment = local.env
    Region      = local.aws_region
    Unit        = local.unit_name
    Owner       = "iac-poc-team"
    ManagedBy   = "terragrunt"
    Repo        = "321xedward/terragrunt"
  }
}

terraform_binary              = "terraform"
terraform_version_constraint  = "= 1.17.3"
terragrunt_version_constraint = "= 1.2.4"

remote_state {
  backend = "s3"

  generate = {
    path      = "backend.tf"
    if_exists = "overwrite_terragrunt"
  }

  config = {
    bucket       = local.state_bucket
    key          = local.state_key
    region       = local.aws_region
    encrypt      = true
    use_lockfile = true

    # El bucket de us-east-1 es compartido: Terragrunt no debe cambiar su configuración.
    disable_bucket_update = local.aws_region == "us-east-1"
  }
}

generate "provider" {
  path      = "provider.tf"
  if_exists = "overwrite_terragrunt"
  contents  = <<-EOF
    provider "aws" {
      region              = "${local.aws_region}"
      allowed_account_ids = ["${local.account_id}"]
    %{if local.deploy_role_arn != ""~}

      assume_role {
        role_arn     = "${local.deploy_role_arn}"
        session_name = "terragrunt-lab-${local.env}"
      }
    %{endif~}

      default_tags {
        tags = ${jsonencode(local.default_tags)}
      }
    }
  EOF
}

# Archivo *_override.tf: los módulos del registry ya declaran required_providers con rangos
# y un segundo bloque normal daría "Duplicate required providers configuration".
generate "versions_override" {
  path      = "versions_override.tf"
  if_exists = "overwrite_terragrunt"
  contents  = <<-EOF
    terraform {
      required_version = "${local.terraform_version}"

      required_providers {
        aws = {
          source  = "hashicorp/aws"
          version = "${local.aws_provider_version}"
        }
        time = {
          source  = "hashicorp/time"
          version = "${local.time_provider_version}"
        }
      }
    }
  EOF
}
