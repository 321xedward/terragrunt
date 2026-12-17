output "alb_sg_id" {
  description = "ID del security group de la capa ALB."
  value       = aws_security_group.alb.id
}

output "app_sg_id" {
  description = "ID del security group de la capa app."
  value       = aws_security_group.app.id
}

output "db_sg_id" {
  description = "ID del security group de la capa db."
  value       = aws_security_group.db.id
}

output "endpoints_sg_id" {
  description = "ID del security group de los VPC endpoints; null si vpc_endpoints = false."
  value       = one(aws_security_group.endpoints[*].id)
}
