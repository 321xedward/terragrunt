# AZ IDs en lugar de nombres: el mapeo nombre -> AZ física cambia entre cuentas.
locals {
  aws_region   = "us-east-1"
  region_short = "use1"
  azs          = ["use1-az1", "use1-az2"]
  cidr_offset  = 0
  state_bucket = "iac-state-141226339241-us-east-1-an"

  # Flag de negocio por mercado; llega al contenedor como variables de ambiente.
  app_market       = "MX"
  app_market_label = "México"
  tip_enabled      = true
}
