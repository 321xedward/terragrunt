locals {
  environments = ["dev", "stage", "prod"]

  regions = {
    use1 = "us-east-1"
    usw2 = "us-west-2"
  }

  pipeline_vars = {
    TG_LAB_MODE              = "#{variables.TG_LAB_MODE}"
    TG_LAB_EXCLUDE           = "#{variables.TG_LAB_EXCLUDE}"
    TG_LAB_ALLOW_DESTROY     = "#{variables.TG_LAB_ALLOW_DESTROY}"
    TG_LAB_ALB_ALLOWED_CIDRS = "#{variables.TG_LAB_ALB_ALLOWED_CIDRS}"
  }
}

resource "aws_codepipeline" "this" {
  name           = local.name_prefix
  role_arn       = data.aws_iam_role.codepipeline.arn
  pipeline_type  = "V2"
  execution_mode = "QUEUED"

  artifact_store {
    location = data.aws_s3_bucket.artifacts.id
    type     = "S3"
  }

  variable {
    name          = "TG_LAB_MODE"
    default_value = "saved-plan"
    description   = "saved-plan o first-deploy."
  }

  # Centinela explícito: un valor vacío no distingue "sin exclusiones" de "variable mal pasada".
  variable {
    name          = "TG_LAB_EXCLUDE"
    default_value = "none"
    description   = "none o units separadas por coma que no se planean ni aplican."
  }

  variable {
    name          = "TG_LAB_ALLOW_DESTROY"
    default_value = "false"
    description   = "true permite planes con acciones delete."
  }

  # Las IPs no van en el repo (es público); "none" deja el ALB cerrado.
  variable {
    name          = "TG_LAB_ALB_ALLOWED_CIDRS"
    default_value = "none"
    description   = "none o CIDRs IPv4 separados por coma (prefijo /16 a /32) que llegan al ALB."
  }

  stage {
    name = "Source"

    action {
      name             = "source"
      category         = "Source"
      owner            = "AWS"
      provider         = "S3"
      version          = "1"
      output_artifacts = ["source"]

      configuration = {
        S3Bucket             = data.aws_s3_bucket.artifacts.id
        S3ObjectKey          = var.source_key
        PollForSourceChanges = "false"
      }
    }
  }

  stage {
    name = "Validate"

    action {
      name            = "lint"
      category        = "Build"
      owner           = "AWS"
      provider        = "CodeBuild"
      version         = "1"
      input_artifacts = ["source"]

      configuration = {
        ProjectName = aws_codebuild_project.pipeline["validate"].name
      }
    }
  }

  stage {
    name = "Bootstrap"

    action {
      name            = "bootstrap_usw2"
      category        = "Build"
      owner           = "AWS"
      provider        = "CodeBuild"
      version         = "1"
      input_artifacts = ["source"]

      configuration = {
        ProjectName = aws_codebuild_project.pipeline["bootstrap"].name
      }
    }
  }

  dynamic "stage" {
    for_each = local.environments
    iterator = env

    content {
      name = env.value

      dynamic "action" {
        for_each = local.regions
        iterator = reg

        content {
          name             = "plan_${reg.key}"
          category         = "Build"
          owner            = "AWS"
          provider         = "CodeBuild"
          version          = "1"
          run_order        = 1
          input_artifacts  = ["source"]
          output_artifacts = ["plan_${env.value}_${reg.key}"]

          configuration = {
            ProjectName = aws_codebuild_project.pipeline["plan"].name
            EnvironmentVariables = jsonencode([
              for k, v in merge(local.pipeline_vars, { TG_ENV = env.value, TG_REGION = reg.value }) :
              { name = k, value = v, type = "PLAINTEXT" }
            ])
          }
        }
      }

      action {
        name      = "approve"
        category  = "Approval"
        owner     = "AWS"
        provider  = "Manual"
        version   = "1"
        run_order = 2

        configuration = {
          CustomData = "Revisar los logs de plan_use1 y plan_usw2 de ${env.value} antes de aprobar."
        }
      }

      dynamic "action" {
        for_each = local.regions
        iterator = reg

        content {
          name            = "apply_${reg.key}"
          category        = "Build"
          owner           = "AWS"
          provider        = "CodeBuild"
          version         = "1"
          run_order       = 3
          input_artifacts = ["source", "plan_${env.value}_${reg.key}"]

          configuration = {
            ProjectName   = aws_codebuild_project.pipeline["apply"].name
            PrimarySource = "source"
            EnvironmentVariables = jsonencode([
              for k, v in merge(local.pipeline_vars, {
                TG_ENV        = env.value
                TG_REGION     = reg.value
                PLAN_ARTIFACT = "plan_${env.value}_${reg.key}"
              }) :
              { name = k, value = v, type = "PLAINTEXT" }
            ])
          }
        }
      }
    }
  }
}
