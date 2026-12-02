# Fixed public IP for the app server, kept in its own stack so that
# "terraform destroy" of the server (in ../) does NOT release it.
# Destroy this stack only when the project is completely finished.
terraform {
  required_version = ">= 1.6"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "region" {
  description = "AWS region."
  type        = string
  default     = "eu-north-1"
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = "DEPI"
      ManagedBy = "Terraform"
    }
  }
}

resource "aws_eip" "app" {
  domain = "vpc"

  tags = {
    Name = "depi-app-ip"
  }
}

output "app_public_ip" {
  description = "Fixed public IP of the app server."
  value       = aws_eip.app.public_ip
}

output "allocation_id" {
  description = "Elastic IP allocation ID."
  value       = aws_eip.app.allocation_id
}
