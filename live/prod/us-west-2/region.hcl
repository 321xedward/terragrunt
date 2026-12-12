# AZ IDs en lugar de nombres: el mapeo nombre -> AZ física cambia entre cuentas.
locals {
  aws_region   = "us-west-2"
  region_short = "usw2"
  azs          = ["usw2-az1", "usw2-az2"]
  cidr_offset  = 1
  state_bucket = "iac-poc-tglab-tfstate-141226339241-us-west-2"
}
