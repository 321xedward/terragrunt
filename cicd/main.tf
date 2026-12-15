data "aws_iam_role" "codebuild" {
  name = "poc-cicd-codebuild-executor"
}

data "aws_iam_role" "codepipeline" {
  name = "poc-cicd-codepipeline-executor"
}

data "aws_s3_bucket" "artifacts" {
  bucket = var.artifacts_bucket
}

locals {
  name_prefix = "iac-poc-tglab"

  common_env = {
    MISE_VERSION       = var.mise_version
    MISE_SHA256        = var.mise_sha256
    TF_IN_AUTOMATION   = "1"
    TG_NON_INTERACTIVE = "true"
  }

  sync_env = {
    SOURCE_REF       = "main"
    REPO_URL         = var.repo_url
    ARTIFACTS_BUCKET = data.aws_s3_bucket.artifacts.id
    SOURCE_KEY       = var.source_key
  }

  # Los buildspecs viajan con el commit sincronizado y se versionan con el código.
  pipeline_projects = {
    validate  = "Lint de modules/ una vez por ejecución, antes del bootstrap."
    bootstrap = "Crea el bucket de state de us-west-2 (idempotente)."
    plan      = "Drift, plan, guardia de destroy y escaneo; publica los planes como artefacto."
    apply     = "Aplica los planes guardados del artefacto de plan."
  }
}

# Sin source no hay repo de donde leer el buildspec: va embebido en el proyecto.
resource "aws_codebuild_project" "sync" {
  name          = "${local.name_prefix}-sync"
  description   = "Clona el repo en SOURCE_REF y publica el zip fuente del pipeline."
  service_role  = data.aws_iam_role.codebuild.arn
  build_timeout = var.build_timeout

  artifacts {
    type = "NO_ARTIFACTS"
  }

  source {
    type      = "NO_SOURCE"
    buildspec = file("${path.module}/buildspecs/sync.yml")
  }

  environment {
    compute_type                = "BUILD_GENERAL1_SMALL"
    image                       = var.codebuild_image
    type                        = "LINUX_CONTAINER"
    image_pull_credentials_type = "CODEBUILD"
    privileged_mode             = false

    dynamic "environment_variable" {
      for_each = local.sync_env

      content {
        name  = environment_variable.key
        value = environment_variable.value
        type  = "PLAINTEXT"
      }
    }
  }

  # El log group lo crea CodeBuild con la inline del executor (/aws/codebuild/iac-poc-*).
  logs_config {
    cloudwatch_logs {
      status     = "ENABLED"
      group_name = "/aws/codebuild/${local.name_prefix}-sync"
    }

    s3_logs {
      status = "DISABLED"
    }
  }
}

resource "aws_codebuild_project" "pipeline" {
  for_each = local.pipeline_projects

  name          = "${local.name_prefix}-${each.key}"
  description   = each.value
  service_role  = data.aws_iam_role.codebuild.arn
  build_timeout = var.build_timeout

  artifacts {
    type = "CODEPIPELINE"
  }

  source {
    type      = "CODEPIPELINE"
    buildspec = "cicd/buildspecs/${each.key}.yml"
  }

  # Sin caché: bajarla y subirla tarda más que instalar los tools verificados contra el lock, y
  # las acciones de distintas regiones se la pisaban.
  cache {
    type = "NO_CACHE"
  }

  environment {
    compute_type                = "BUILD_GENERAL1_SMALL"
    image                       = var.codebuild_image
    type                        = "LINUX_CONTAINER"
    image_pull_credentials_type = "CODEBUILD"
    privileged_mode             = false

    dynamic "environment_variable" {
      for_each = local.common_env

      content {
        name  = environment_variable.key
        value = environment_variable.value
        type  = "PLAINTEXT"
      }
    }
  }

  logs_config {
    cloudwatch_logs {
      status     = "ENABLED"
      group_name = "/aws/codebuild/${local.name_prefix}-${each.key}"
    }

    s3_logs {
      status = "DISABLED"
    }
  }
}
