# Mismo account_id en todos los ambientes mientras el multi-cuenta sea simulado.
locals {
  account_id      = "141226339241"
  deploy_role_arn = "" # Vacío: sin assume_role, se usan las credenciales del entorno.

  # El de us-east-1 es compartido: solo se usa el prefijo terragrunt-lab/.
  state_buckets = {
    us-east-1 = "iac-state-141226339241-us-east-1-an"
    us-west-2 = "iac-poc-tglab-tfstate-141226339241-us-west-2"
  }

  # Bucket regional (<prefijo>-<región>) al que la remediación de la organización manda los access logs de los ALB.
  elb_access_logs_bucket_prefix = "prod-s3-elb-logs"
}
