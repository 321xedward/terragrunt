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
  default     = [80]

  validation {
    condition     = length(var.alb_listener_ports) > 0 && length(distinct(var.alb_listener_ports)) == length(var.alb_listener_ports) && alltrue([for p in var.alb_listener_ports : p >= 1 && p <= 65535 && floor(p) == p])
    error_message = "alb_listener_ports debe tener al menos un puerto entero entre 1 y 65535, sin repetidos."
  }
}

# Sin default: el llamador decide quién llega al ALB; una lista vacía lo deja cerrado.
variable "alb_ingress_cidrs_ipv4" {
  description = "CIDRs IPv4 que pueden llegar a los listeners del ALB. Lista vacía = ALB cerrado."
  type        = list(string)
  nullable    = false

  validation {
    condition = alltrue([
      for c in var.alb_ingress_cidrs_ipv4 :
      !strcontains(c, ":") && can(cidrhost(c, 0)) && can(tonumber(split("/", c)[1])) &&
      try("${cidrhost(c, 0)}/${split("/", c)[1]}" == c, false)
    ])
    error_message = "alb_ingress_cidrs_ipv4 solo acepta CIDRs IPv4 válidos en forma canónica (p. ej. 10.20.0.0/16; no 10.20.0.1/16 ni IPv6)."
  }

  validation {
    condition     = alltrue([for c in var.alb_ingress_cidrs_ipv4 : try(tonumber(split("/", c)[1]) >= var.alb_min_prefix_length, false)])
    error_message = "Cada CIDR de alb_ingress_cidrs_ipv4 debe tener un prefijo de al menos alb_min_prefix_length (0.0.0.0/0 y rangos amplios como 0.0.0.0/1 se rechazan)."
  }

  validation {
    condition     = length(distinct(var.alb_ingress_cidrs_ipv4)) == length(var.alb_ingress_cidrs_ipv4)
    error_message = "alb_ingress_cidrs_ipv4 no puede tener CIDRs repetidos."
  }
}

variable "alb_min_prefix_length" {
  description = "Prefijo mínimo aceptado en alb_ingress_cidrs_ipv4 (16 por defecto; nunca menos de 8)."
  type        = number
  default     = 16

  validation {
    condition     = var.alb_min_prefix_length >= 8 && var.alb_min_prefix_length <= 32 && floor(var.alb_min_prefix_length) == var.alb_min_prefix_length
    error_message = "alb_min_prefix_length debe ser un entero entre 8 y 32."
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

variable "vpc_endpoints" {
  description = "Crea el SG de los VPC endpoints y el egress HTTPS de app hacia ellos y hacia la prefix list de S3."
  type        = bool
  default     = false
}

variable "app_internet_egress" {
  description = "Mantiene el egress HTTPS de app hacia 0.0.0.0/0; con VPC endpoints ya no hace falta."
  type        = bool
  default     = true

  validation {
    condition     = var.app_internet_egress || var.vpc_endpoints
    error_message = "Sin app_internet_egress ni vpc_endpoints la capa app no tiene salida HTTPS: no podría bajar la imagen."
  }
}

variable "tags" {
  description = "Tags adicionales para los security groups (los comunes vienen de default_tags del provider)."
  type        = map(string)
  default     = {}
}
