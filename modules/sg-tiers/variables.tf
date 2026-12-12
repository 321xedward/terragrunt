variable "name_prefix" {
  description = "Prefijo de nombres, p. ej. tglab-dev-use1."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{0,40}[a-z0-9]$", var.name_prefix))
    error_message = "name_prefix debe tener 2-42 caracteres: minúsculas, dígitos y guiones, sin guion al inicio o al final."
  }
}

variable "vpc_id" {
  description = "ID de la VPC donde se crean los security groups."
  type        = string

  validation {
    condition     = can(regex("^vpc-[0-9a-f]{8,17}$", var.vpc_id))
    error_message = "vpc_id debe tener el formato vpc-xxxxxxxx (8 a 17 caracteres hexadecimales)."
  }
}

variable "alb_listener_ports" {
  description = "Puertos TCP que el SG del ALB acepta desde alb_ingress_cidrs_ipv4."
  type        = list(number)
  default     = [80, 443]

  validation {
    condition     = length(var.alb_listener_ports) > 0 && alltrue([for p in var.alb_listener_ports : p >= 1 && p <= 65535 && floor(p) == p])
    error_message = "alb_listener_ports debe tener al menos un puerto entero entre 1 y 65535."
  }
}

variable "alb_ingress_cidrs_ipv4" {
  description = "CIDRs IPv4 que pueden llegar a los listeners del ALB."
  type        = list(string)
  default     = ["0.0.0.0/0"]

  validation {
    condition     = length(var.alb_ingress_cidrs_ipv4) > 0 && alltrue([for c in var.alb_ingress_cidrs_ipv4 : can(cidrhost(c, 0)) && !strcontains(c, ":")])
    error_message = "alb_ingress_cidrs_ipv4 debe tener al menos un CIDR IPv4 válido."
  }
}

variable "app_port" {
  description = "Puerto TCP de la capa app (solo accesible desde el SG del ALB)."
  type        = number
  default     = 8080

  validation {
    condition     = var.app_port >= 1 && var.app_port <= 65535 && floor(var.app_port) == var.app_port
    error_message = "app_port debe ser un entero entre 1 y 65535."
  }
}

variable "db_port" {
  description = "Puerto TCP de la capa db (solo accesible desde el SG de app)."
  type        = number
  default     = 5432

  validation {
    condition     = var.db_port >= 1 && var.db_port <= 65535 && floor(var.db_port) == var.db_port
    error_message = "db_port debe ser un entero entre 1 y 65535."
  }
}

variable "tags" {
  description = "Tags adicionales para los security groups (los comunes vienen de default_tags del provider)."
  type        = map(string)
  default     = {}
}
