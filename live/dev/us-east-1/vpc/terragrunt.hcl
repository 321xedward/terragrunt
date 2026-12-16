include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "tfr:///terraform-aws-modules/vpc/aws?version=6.9.0"
}

inputs = {
  name = values.name
  cidr = values.cidr

  # Recibe AZ IDs; el módulo los asigna a availability_zone_id.
  azs             = values.azs
  public_subnets  = values.public_subnets
  private_subnets = values.private_subnets

  # Flow logs requieren IAM y CloudWatch Logs, que el rol de despliegue no tiene.
  enable_nat_gateway      = false
  enable_flow_log         = false
  map_public_ip_on_launch = false

  # El NACL default lo gestiona la organización (agrega sus DENY); Terraform solo lo deja de seguir.
  manage_default_network_acl = false
}
