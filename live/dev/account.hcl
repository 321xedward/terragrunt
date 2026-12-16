# Mismo account_id en todos los ambientes mientras el multi-cuenta sea simulado.
locals {
  account_id      = "141226339241"
  deploy_role_arn = "" # Vacío: sin assume_role, se usan las credenciales del entorno.

  # Bucket regional (<prefijo>-<región>) al que la remediación de la organización manda los access logs de los ALB.
  elb_access_logs_bucket_prefix = "prod-s3-elb-logs"
}
