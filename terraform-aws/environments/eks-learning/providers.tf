terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }

  backend "s3" {
    bucket       = "ecommerce-tfstate-rabiul01"
    key          = "eks-learning/terraform.tfstate"
    region       = "ap-south-1"
    use_lockfile = true
    encrypt      = true
  }
}

provider "aws" {
  region = "ap-south-1"

  default_tags {
    tags = {
      project    = "ecommerce"
      stack      = "eks-learning"
      managed_by = "terraform"
    }
  }
}
