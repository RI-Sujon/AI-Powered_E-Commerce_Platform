variable "region" { type = string }

variable "task_role_id" {
  type        = string
  description = "Role of the API container. It gets permission to call the two models, and nothing else"
}

# "apac." is an inference profile: you call it in Mumbai, and AWS runs it in one of its Asia Pacific regions.
variable "chat_model" {
  type    = string
  default = "apac.amazon.nova-lite-v1:0"
}

variable "embedding_model" {
  type    = string
  default = "amazon.titan-embed-text-v2:0"
}

data "aws_caller_identity" "current" {}

# On Azure this was the role "Cognitive Services OpenAI User" on the OpenAI account.
data "aws_iam_policy_document" "invoke" {
  statement {
    actions = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]

    resources = [
      "arn:aws:bedrock:${var.region}:${data.aws_caller_identity.current.account_id}:inference-profile/${var.chat_model}",
      "arn:aws:bedrock:*::foundation-model/${trimprefix(var.chat_model, "apac.")}", # * = the regions behind the profile
      "arn:aws:bedrock:${var.region}::foundation-model/${var.embedding_model}",
    ]
  }
}

resource "aws_iam_role_policy" "invoke" {
  name   = "invoke-bedrock"
  role   = var.task_role_id
  policy = data.aws_iam_policy_document.invoke.json
}

# Settings for the API container. There is no key, because the role is enough.
output "env_vars" {
  value = {
    Ai__Provider            = "Bedrock"
    Bedrock__Region         = var.region
    Bedrock__ChatModel      = var.chat_model
    Bedrock__EmbeddingModel = var.embedding_model
  }
}
