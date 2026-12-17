variable "region" {
  description = "Región donde viven los proyectos CodeBuild y el pipeline."
  type        = string
  default     = "us-east-1"
}

variable "account_id" {
  description = "Cuenta AWS del laboratorio; el provider rechaza cualquier otra."
  type        = string
  default     = "141226339241"
}

variable "artifacts_bucket" {
  description = "Bucket de artefactos de CodePipeline (existente, del admin)."
  type        = string
  default     = "iac-poc-cp-artifacts-141226339241-us-east-1"
}

variable "source_key" {
  description = "Key del zip de código fuente que escribe el build de sync y lee el pipeline."
  type        = string
  default     = "sources/terragrunt-lab/source.zip"
}

variable "repo_url" {
  description = "URL HTTPS del repositorio público que clona el build de sync."
  type        = string
  default     = "https://github.com/321xedward/terragrunt.git"
}

variable "enable_app_ci" {
  description = "Crea el proyecto app-ci y su webhook; requiere la credencial de GitHub importada en CodeBuild."
  type        = bool
  default     = true
}

variable "app_repo_url" {
  description = "URL HTTPS del repositorio de la app que construye y despliega el proyecto app-ci."
  type        = string
  default     = "https://github.com/321xedward/tglab-hola.git"
}

variable "app_branch" {
  description = "Rama de la app cuyos push disparan el build y despliegue en dev."
  type        = string
  default     = "main"
}

variable "codebuild_image" {
  description = "Imagen administrada de CodeBuild, con tag de versión exacta."
  type        = string
  default     = "aws/codebuild/amazonlinux-x86_64-standard:6.0-26.10.28"
}

variable "mise_version" {
  description = "Versión exacta de mise que instala cada build."
  type        = string
  default     = "2026.12.6"
}

variable "mise_sha256" {
  description = "SHA256 de mise-v<version>-linux-x64.tar.gz según el SHASUMS256.txt del release."
  type        = string
  default     = "073b574ef96a105ce36b0a7cfd714f5f2030b4da6639a5189e08cf95d32377a8"
}

variable "build_timeout" {
  description = "Timeout de cada build en minutos."
  type        = number
  default     = 60
}
