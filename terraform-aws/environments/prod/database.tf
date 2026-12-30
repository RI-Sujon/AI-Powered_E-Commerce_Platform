resource "aws_db_subnet_group" "this" {
  name       = "ecommerce-prod"
  subnet_ids = module.network.subnet_ids
}

resource "aws_db_instance" "postgres" {
  identifier             = "ecommerce-prod"
  engine                 = "postgres"
  engine_version         = "16"
  instance_class         = "db.t3.micro"
  allocated_storage      = 20
  storage_type           = "gp3"
  storage_encrypted      = true
  db_name                = "ecommercedb_prod"
  username               = "postgres"
  password               = var.postgres_admin_password
  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.db.id]
  publicly_accessible    = false

  # Learning settings: they make destroy quick and complete. A real production database needs the opposite:
  # backups, a final snapshot, deletion_protection = true and multi_az = true.
  backup_retention_period = 0
  skip_final_snapshot     = true
  apply_immediately       = true
}
