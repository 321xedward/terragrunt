# Mismo account_id en todos los ambientes mientras el multi-cuenta sea simulado.
locals {
  account_id      = "141226339241"
  deploy_role_arn = "" # Vacío: sin assume_role, se usan las credenciales del entorno.
}
