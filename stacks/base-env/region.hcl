# root.hcl lo encuentra con find_in_parent_folders. No tiene datos propios: expone la región y el bucket de state
# que live/<env>/terragrunt.stack.hcl pasa como values (los values se resuelven desde este directorio).
locals {
  aws_region   = values.aws_region
  region_short = values.region_short
  state_bucket = values.state_bucket
}
