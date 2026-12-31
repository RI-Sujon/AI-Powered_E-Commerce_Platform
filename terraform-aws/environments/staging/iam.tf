# Trust policy: only ECS tasks may use these roles.
data "aws_iam_policy_document" "ecs_tasks_trust" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

# Execution role: used by ECS itself to pull the image, write logs and read secrets.
resource "aws_iam_role" "execution" {
  name               = "ecommerce-staging-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_trust.json
}

resource "aws_iam_role_policy_attachment" "execution" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

data "aws_iam_policy_document" "read_secrets" {
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = concat([for s in aws_secretsmanager_secret.app : s.arn], [data.aws_secretsmanager_secret.dev_admin_connection.arn])
  }
}

resource "aws_iam_role_policy" "read_secrets" {
  name   = "read-secrets"
  role   = aws_iam_role.execution.id
  policy = data.aws_iam_policy_document.read_secrets.json
}

# Task role: used by YOUR CODE. This is the managed identity of the app. It has no permissions yet;
# the Bedrock phase adds them here.
resource "aws_iam_role" "api_task" {
  name               = "ecommerce-staging-api-task"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_trust.json
}
