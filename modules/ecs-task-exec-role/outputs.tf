output "arn" {
  description = "ARN del execution role."
  value       = aws_iam_role.this.arn
}

output "name" {
  description = "Nombre del execution role."
  value       = aws_iam_role.this.name
}
