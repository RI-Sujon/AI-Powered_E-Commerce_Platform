resource "aws_cloudwatch_log_group" "this" {
  name              = "/ecs/${var.name}"
  retention_in_days = 3
}

locals {
  environment = [for k, v in var.env_vars : { name = k, value = v }]
  secrets     = [for k, arn in var.secrets : { name = k, valueFrom = arn }]

  log_options = {
    "awslogs-group"         = aws_cloudwatch_log_group.this.name
    "awslogs-region"        = var.region
    "awslogs-stream-prefix" = "app"
  }

  # Only for an app that shares a database server: creates the app's own database and user on it, and stops.
  # It is the only container that gets the admin connection.
  create_db_container = {
    name             = "create-db"
    image            = "public.ecr.aws/docker/library/postgres:16-alpine" # has psql, the PostgreSQL command line
    essential        = false
    entryPoint       = ["/bin/sh", "-c"]
    command          = [replace(file("${path.module}/create-db.sh"), "\r", "")]
    secrets          = concat(local.secrets, [{ name = "ADMIN_CONNECTION", valueFrom = coalesce(var.admin_connection_secret_arn, "unused") }])
    logConfiguration = { logDriver = "awslogs", options = local.log_options }
  }

  wait_for_create_db = { dependsOn = [{ containerName = "create-db", condition = "SUCCESS" }] }

  # Runs before the app, updates the database, and stops. If it fails, the app does not start and the old version stays.
  migrate_container = {
    name             = "migrate"
    image            = var.image
    essential        = false
    entryPoint       = ["/app/efbundle"]
    environment      = local.environment
    secrets          = local.secrets
    logConfiguration = { logDriver = "awslogs", options = local.log_options }
  }

  wait_for_migrate = { dependsOn = [{ containerName = "migrate", condition = "SUCCESS" }] }
}

# WHAT to run: image, size, settings, secrets, logs.
resource "aws_ecs_task_definition" "this" {
  family                   = var.name
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.cpu
  memory                   = var.memory
  execution_role_arn       = var.execution_role_arn
  task_role_arn            = var.task_role_arn

  container_definitions = jsonencode(concat(
    [for c in [local.create_db_container] : c if var.create_database],
    [for c in [local.migrate_container] : merge(c, { for k, v in local.wait_for_create_db : k => v if var.create_database }) if var.run_migrations],
    [merge(
      {
        name             = var.name
        image            = var.image
        essential        = true
        portMappings     = [{ containerPort = 8080 }]
        environment      = local.environment
        secrets          = local.secrets
        logConfiguration = { logDriver = "awslogs", options = local.log_options }
      },
      { for k, v in local.wait_for_migrate : k => v if var.run_migrations },
    )],
  ))
}

# The list of healthy containers that the load balancer may send requests to.
resource "aws_lb_target_group" "this" {
  name                 = var.name
  port                 = 8080
  protocol             = "HTTP"
  target_type          = "ip"
  vpc_id               = var.vpc_id
  deregistration_delay = 10

  health_check {
    path     = "/health"
    interval = 15
    timeout  = 10
  }
}

# Which URLs go to this app.
resource "aws_lb_listener_rule" "this" {
  listener_arn = var.listener_arn
  priority     = var.rule_priority

  condition {
    path_pattern { values = var.path_patterns }
  }

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this.arn
  }
}

# HOW MANY to run, and where.
resource "aws_ecs_service" "this" {
  name                              = var.name
  cluster                           = var.cluster_id
  task_definition                   = aws_ecs_task_definition.this.arn
  desired_count                     = 1
  launch_type                       = "FARGATE"
  health_check_grace_period_seconds = 120
  wait_for_steady_state             = true # apply finishes only when the app is healthy

  network_configuration {
    subnets          = var.subnet_ids
    security_groups  = [var.security_group_id]
    assign_public_ip = true # needed to pull images without a NAT gateway
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.this.arn
    container_name   = var.name
    container_port   = 8080
  }

  depends_on = [aws_lb_listener_rule.this]
}
