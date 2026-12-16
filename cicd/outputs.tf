output "codebuild_projects" {
  description = "Nombre y ARN de cada proyecto CodeBuild."
  value = merge(
    { sync = { name = aws_codebuild_project.sync.name, arn = aws_codebuild_project.sync.arn } },
    { for k, p in aws_codebuild_project.pipeline : k => { name = p.name, arn = p.arn } },
  )
}

output "app_ci" {
  description = "Proyecto CodeBuild de la app y URL de su webhook en GitHub; null si enable_app_ci = false."
  value = var.enable_app_ci ? {
    name        = aws_codebuild_project.app_ci[0].name
    arn         = aws_codebuild_project.app_ci[0].arn
    webhook_url = aws_codebuild_webhook.app_ci[0].url
  } : null
}

output "pipeline_name" {
  description = "Nombre del pipeline."
  value       = aws_codepipeline.this.name
}

output "pipeline_arn" {
  description = "ARN del pipeline."
  value       = aws_codepipeline.this.arn
}

output "source_location" {
  description = "Ubicación S3 del zip fuente que escribe el build de sync."
  value       = "s3://${data.aws_s3_bucket.artifacts.id}/${var.source_key}"
}
