variable "github_subjects" {
  description = "Which GitHub workflow runs may use the deploy role"
  type        = list(string)
}

# Tells AWS to trust sign-in tokens issued by GitHub Actions.
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

# Trust policy: WHO may use the role.
data "aws_iam_policy_document" "github_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = var.github_subjects
    }
  }
}

resource "aws_iam_role" "github_deploy" {
  name               = "github-deploy"
  assume_role_policy = data.aws_iam_policy_document.github_trust.json
}

# Permission policies: WHAT the role may do. PowerUserAccess is everything except IAM...
resource "aws_iam_role_policy_attachment" "power_user" {
  role       = aws_iam_role.github_deploy.name
  policy_arn = "arn:aws:iam::aws:policy/PowerUserAccess"
}

# ...and each app stack also creates two IAM roles, so allow only roles with our prefixes.
data "aws_iam_policy_document" "manage_app_roles" {
  statement {
    actions   = ["iam:*"]
    resources = [for env in ["dev", "staging", "prod"] : "arn:aws:iam::*:role/ecommerce-${env}-*"]
  }
}

resource "aws_iam_role_policy" "manage_app_roles" {
  name   = "manage-app-roles"
  role   = aws_iam_role.github_deploy.id
  policy = data.aws_iam_policy_document.manage_app_roles.json
}

output "github_deploy_role_arn" { value = aws_iam_role.github_deploy.arn }
