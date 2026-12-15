provider "aws" {
  region              = var.region
  allowed_account_ids = [var.account_id]

  default_tags {
    tags = {
      Project     = "terragrunt-lab"
      Environment = "shared"
      Region      = var.region
      Unit        = "cicd"
      Owner       = "iac-poc-team"
      ManagedBy   = "terraform"
      Repo        = "321xedward/terragrunt"
    }
  }
}
