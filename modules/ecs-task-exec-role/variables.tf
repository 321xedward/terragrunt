variable "name" {
  description = "Nombre del rol, p. ej. tglab-dev-use1-hola-exec."
  type        = string

  validation {
    condition     = can(regex("^tglab-[a-z0-9-]{1,57}$", var.name))
    error_message = "name debe empezar con tglab- y tener hasta 64 caracteres: minúsculas, dígitos y guiones."
  }
}

variable "permissions_boundary_arn" {
  description = "ARN de la permissions boundary tglab-permissions-boundary; el admin solo permite crear roles con ella."
  type        = string

  validation {
    condition     = can(regex("^arn:aws:iam::[0-9]{12}:policy/([A-Za-z0-9+=,.@_-]+/)*tglab-permissions-boundary$", var.permissions_boundary_arn))
    error_message = "permissions_boundary_arn debe ser el ARN de la política tglab-permissions-boundary."
  }
}

variable "ecr_repository_arns" {
  description = "ARNs de los repos ECR de los que la tarea baja imágenes."
  type        = list(string)
  nullable    = false

  validation {
    condition     = length(var.ecr_repository_arns) > 0 && alltrue([for a in var.ecr_repository_arns : can(regex("^arn:aws:ecr:[a-z0-9-]+:[0-9]{12}:repository/[a-z0-9][a-z0-9._/-]*$", a))])
    error_message = "ecr_repository_arns debe tener al menos un ARN de repositorio ECR, sin comodines."
  }
}

variable "log_group_arns" {
  description = "ARNs de los log groups donde la tarea escribe con awslogs; vacío = sin permisos de logs."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for a in var.log_group_arns : can(regex("^arn:aws:logs:[a-z0-9-]+:[0-9]{12}:log-group:/ecs/tglab-[A-Za-z0-9._/-]+$", a))])
    error_message = "log_group_arns solo acepta ARNs de log groups /ecs/tglab-*, sin el sufijo :*."
  }
}

variable "tags" {
  description = "Tags adicionales del rol."
  type        = map(string)
  default     = {}
  nullable    = false
}
