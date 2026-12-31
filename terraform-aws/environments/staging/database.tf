# Staging has no database server of its own. It uses dev's server, with its own database and its own user.
# The Free plan refused a third server, so dev and staging share one, and prod has a separate one.
data "aws_db_instance" "dev" {
  db_instance_identifier = "ecommerce-dev"
}

data "aws_security_group" "dev_db" {
  name   = "ecommerce-dev-db"
  vpc_id = data.aws_vpc.dev.id
}

# The admin connection of dev's server. Only the create-db container uses it, to create ecommercedb_staging.
data "aws_secretsmanager_secret" "dev_admin_connection" {
  name = "ecommerce-dev/ConnectionStrings__DefaultConnection"
}
