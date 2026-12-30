module "network" {
  source = "../../modules/network"
  name   = "ecommerce-staging"
}

# Security groups: a chain where each link accepts traffic only from the one before it.
resource "aws_security_group" "alb" {
  name   = "ecommerce-staging-alb"
  vpc_id = module.network.vpc_id
}

resource "aws_security_group" "app" {
  name   = "ecommerce-staging-app"
  vpc_id = module.network.vpc_id
}

resource "aws_security_group" "db" {
  name   = "ecommerce-staging-db"
  vpc_id = module.network.vpc_id
}

resource "aws_vpc_security_group_ingress_rule" "alb_from_internet" {
  security_group_id = aws_security_group.alb.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

resource "aws_vpc_security_group_ingress_rule" "app_from_alb" {
  security_group_id            = aws_security_group.app.id
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
}

resource "aws_vpc_security_group_ingress_rule" "db_from_app" {
  security_group_id            = aws_security_group.db.id
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

# Outgoing traffic: the load balancer talks to the app; the app also needs ECR, logs and secrets.
resource "aws_vpc_security_group_egress_rule" "all_out" {
  for_each          = { alb = aws_security_group.alb.id, app = aws_security_group.app.id }
  security_group_id = each.value
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}
