terraform {
  required_version = ">= 1.6"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

# Credentials come from the environment (AWS_PROFILE=depi or exported
# temporary credentials). Nothing secret is stored in this code.
provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = "DEPI"
      ManagedBy = "Terraform"
    }
  }
}
