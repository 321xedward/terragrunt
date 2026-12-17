terraform {
  required_version = "1.17.3"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "6.75.0"
    }
  }

  # State compartido: solo bajo terragrunt-lab/; el lock es un objeto .tflock en S3.
  backend "s3" {
    bucket       = "iac-state-141226339241-us-east-1-an"
    key          = "terragrunt-lab/cicd/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}
