terraform {
  required_version = "1.17.3"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "6.75.0"
    }
  }

  # El path se pasa en init: los bloques backend no expanden "~" ni variables.
  backend "local" {}
}
