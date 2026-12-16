# Mínimos: las versiones exactas las fijan root.hcl y los lock files de cada unit.
terraform {
  required_version = ">= 1.17.3"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.75.0"
    }
  }
}
