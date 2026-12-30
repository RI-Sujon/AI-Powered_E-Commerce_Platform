# One repository per image. On Azure, one ACR held both.
resource "aws_ecr_repository" "app" {
  for_each     = toset(["ecommerceapp-api", "ecommerceapp-web"])
  name         = each.key
  force_delete = true # lets destroy remove a repository that still holds images
}

output "repository_urls" {
  value = { for name, repo in aws_ecr_repository.app : name => repo.repository_url }
}
