output "codebuild_projects" {
  description = "Nombre y ARN de cada proyecto CodeBuild."
  value = merge(
    { sync = { name = aws_codebuild_project.sync.name, arn = aws_codebuild_project.sync.arn } },
    { for k, p in aws_codebuild_project.pipeline : k => { name = p.name, arn = p.arn } },
  )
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
