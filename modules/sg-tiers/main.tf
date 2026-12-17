# Descripciones en ASCII: la API de EC2 rechaza acentos.

locals {
  # Claves por puerto e índice, sin el CIDR: cambiar una IP es un update in-place y no un reemplazo.
  alb_ingress = merge([
    for port in var.alb_listener_ports : {
      for i, cidr in var.alb_ingress_cidrs_ipv4 : "${port}-${i}" => { cidr = cidr, port = port, index = i }
    }
  ]...)
}

resource "aws_security_group" "alb" {
  name        = "${var.name_prefix}-sg-alb"
  description = "ALB tier - listeners from allowed CIDRs"
  vpc_id      = var.vpc_id
  tags        = merge(var.tags, { Name = "${var.name_prefix}-sg-alb", Tier = "alb" })
}

resource "aws_security_group" "app" {
  name        = "${var.name_prefix}-sg-app"
  description = "App tier - app port only from ALB tier"
  vpc_id      = var.vpc_id
  tags        = merge(var.tags, { Name = "${var.name_prefix}-sg-app", Tier = "app" })
}

resource "aws_security_group" "db" {
  name        = "${var.name_prefix}-sg-db"
  description = "DB tier - db port only from app tier"
  vpc_id      = var.vpc_id
  tags        = merge(var.tags, { Name = "${var.name_prefix}-sg-db", Tier = "db" })
}

resource "aws_vpc_security_group_ingress_rule" "alb_listeners" {
  for_each = local.alb_ingress

  security_group_id = aws_security_group.alb.id
  description       = "Listener ${each.value.port} from allowed CIDR ${each.value.index}"
  ip_protocol       = "tcp"
  from_port         = each.value.port
  to_port           = each.value.port
  cidr_ipv4         = each.value.cidr
}

resource "aws_vpc_security_group_egress_rule" "alb_to_app" {
  security_group_id            = aws_security_group.alb.id
  description                  = "To app tier on app port"
  ip_protocol                  = "tcp"
  from_port                    = var.app_port
  to_port                      = var.app_port
  referenced_security_group_id = aws_security_group.app.id
}

resource "aws_vpc_security_group_ingress_rule" "app_from_alb" {
  security_group_id            = aws_security_group.app.id
  description                  = "App port from ALB tier"
  ip_protocol                  = "tcp"
  from_port                    = var.app_port
  to_port                      = var.app_port
  referenced_security_group_id = aws_security_group.alb.id
}

# Sin NAT ni VPC endpoints, las tareas salen a internet solo por HTTPS (registry de la imagen y APIs de AWS).
resource "aws_vpc_security_group_egress_rule" "app_https_out" {
  count = var.app_internet_egress ? 1 : 0

  security_group_id = aws_security_group.app.id
  description       = "HTTPS outbound IPv4"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
}

moved {
  from = aws_vpc_security_group_egress_rule.app_all
  to   = aws_vpc_security_group_egress_rule.app_https_out
}

moved {
  from = aws_vpc_security_group_egress_rule.app_https_out
  to   = aws_vpc_security_group_egress_rule.app_https_out[0]
}

data "aws_region" "current" {
  count = var.vpc_endpoints ? 1 : 0
}

# Prefix list administrada por AWS para el gateway endpoint de S3 (capas de las imágenes de ECR).
data "aws_ec2_managed_prefix_list" "s3" {
  count = var.vpc_endpoints ? 1 : 0

  name = "com.amazonaws.${data.aws_region.current[0].region}.s3"
}

resource "aws_security_group" "endpoints" {
  count = var.vpc_endpoints ? 1 : 0

  name        = "${var.name_prefix}-sg-endpoints"
  description = "VPC interface endpoints - HTTPS only from app tier"
  vpc_id      = var.vpc_id
  tags        = merge(var.tags, { Name = "${var.name_prefix}-sg-endpoints", Tier = "endpoints" })
}

resource "aws_vpc_security_group_ingress_rule" "endpoints_from_app" {
  count = var.vpc_endpoints ? 1 : 0

  security_group_id            = aws_security_group.endpoints[0].id
  description                  = "HTTPS from app tier"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = aws_security_group.app.id
}

resource "aws_vpc_security_group_egress_rule" "app_to_endpoints" {
  count = var.vpc_endpoints ? 1 : 0

  security_group_id            = aws_security_group.app.id
  description                  = "HTTPS to VPC interface endpoints"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = aws_security_group.endpoints[0].id
}

resource "aws_vpc_security_group_egress_rule" "app_to_s3" {
  count = var.vpc_endpoints ? 1 : 0

  security_group_id = aws_security_group.app.id
  description       = "HTTPS to S3 gateway endpoint"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  prefix_list_id    = data.aws_ec2_managed_prefix_list.s3[0].id
}

# La capa db no tiene reglas de egress.
resource "aws_vpc_security_group_ingress_rule" "db_from_app" {
  security_group_id            = aws_security_group.db.id
  description                  = "DB port from app tier"
  ip_protocol                  = "tcp"
  from_port                    = var.db_port
  to_port                      = var.db_port
  referenced_security_group_id = aws_security_group.app.id
}
