data "aws_region" "current" {}

# Read-only, like the data blocks for the shared ACR on Azure.
data "aws_ecr_repository" "app" {
  for_each = toset(["ecommerceapp-api", "ecommerceapp-web"])
  name     = each.key
}

resource "aws_ecs_cluster" "this" {
  name = "ecommerce-staging"
}

resource "aws_lb" "this" {
  name               = "ecommerce-staging"
  load_balancer_type = "application"
  subnets            = data.aws_subnets.dev.ids
  security_groups    = [aws_security_group.alb.id]
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "No rule matched"
      status_code  = "404"
    }
  }
}

# AI: lets the API call Amazon Bedrock, and tells it which models to use.
module "bedrock" {
  source       = "../../modules/bedrock"
  region       = data.aws_region.current.region
  task_role_id = aws_iam_role.api_task.id
}

module "api" {
  source             = "../../modules/ecs-service"
  name               = "ecommerce-api-staging"
  region             = data.aws_region.current.region
  cluster_id         = aws_ecs_cluster.this.id
  image              = "${data.aws_ecr_repository.app["ecommerceapp-api"].repository_url}:${var.image_tag}"
  vpc_id             = data.aws_vpc.dev.id
  subnet_ids         = data.aws_subnets.dev.ids
  security_group_id  = aws_security_group.app.id
  listener_arn       = aws_lb_listener.http.arn
  path_patterns      = ["/api/*", "/ai/*"]
  rule_priority      = 10
  execution_role_arn = aws_iam_role.execution.arn
  task_role_arn      = aws_iam_role.api_task.arn

  # Before the API starts: create ecommercedb_staging on dev's server (only the first time), then update its tables.
  create_database             = true
  admin_connection_secret_arn = data.aws_secretsmanager_secret.dev_admin_connection.arn
  run_migrations              = true

  env_vars = merge(module.bedrock.env_vars, {
    ASPNETCORE_ENVIRONMENT = "Staging"
    Jwt__Issuer            = "ECommerceProject"
    Jwt__Audience          = "ECommerceProjectUsers"
    Jwt__ExpiryMinutes     = "60"
  })

  secrets = { for name, version in aws_secretsmanager_secret_version.app : name => version.secret_arn }

  depends_on = [aws_iam_role_policy.read_secrets, aws_iam_role_policy_attachment.execution]
}

module "web" {
  source             = "../../modules/ecs-service"
  name               = "ecommerce-web-staging"
  region             = data.aws_region.current.region
  cluster_id         = aws_ecs_cluster.this.id
  image              = "${data.aws_ecr_repository.app["ecommerceapp-web"].repository_url}:${var.image_tag}"
  vpc_id             = data.aws_vpc.dev.id
  subnet_ids         = data.aws_subnets.dev.ids
  security_group_id  = aws_security_group.app.id
  listener_arn       = aws_lb_listener.http.arn
  path_patterns      = ["/*"]
  rule_priority      = 100
  execution_role_arn = aws_iam_role.execution.arn
  task_role_arn      = null

  env_vars = {
    ASPNETCORE_ENVIRONMENT = "Staging"
    ApiBaseUrl             = "http://${aws_lb.this.dns_name}"
  }

  depends_on = [aws_iam_role_policy_attachment.execution]
}

output "web_url" { value = "http://${aws_lb.this.dns_name}" }
