locals {
  secrets = {
    "ConnectionStrings__DefaultConnection" = "Host=${data.aws_db_instance.dev.address};Database=ecommercedb_staging;Username=ecommerce_staging;Password=${var.postgres_admin_password};SSL Mode=Require;"
    "Jwt__Key"                             = var.jwt_key
  }
}

resource "aws_secretsmanager_secret" "app" {
  for_each                = toset(["ConnectionStrings__DefaultConnection", "Jwt__Key"])
  name                    = "ecommerce-staging/${each.key}"
  recovery_window_in_days = 0 # delete at once, so the next apply can use the same name
}

resource "aws_secretsmanager_secret_version" "app" {
  for_each      = aws_secretsmanager_secret.app
  secret_id     = each.value.id
  secret_string = local.secrets[each.key]
}
