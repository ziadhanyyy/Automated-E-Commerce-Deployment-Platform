variable "region" {
  description = "AWS region for the app server."
  type        = string
  default     = "eu-north-1"
}

variable "instance_type" {
  description = "EC2 instance type for app (same as the tools server)."
  type        = string
  default     = "m7i-flex.large"
}

variable "root_volume_size" {
  description = "Root disk size in GB."
  type        = number
  default     = 30
}

variable "ansible_public_key" {
  description = "Public half of ~/.ssh/ansible_key on the tools server (cat ~/.ssh/ansible_key.pub)."
  type        = string

  validation {
    condition     = can(regex("^ssh-ed25519 ", var.ansible_public_key))
    error_message = "Expected an ed25519 public key starting with 'ssh-ed25519 '."
  }
}

variable "tools_security_group_id" {
  description = "Security group ID of the tools server. It may reach SSH (22) and the Kubernetes API (6443) on app."
  type        = string

  validation {
    condition     = can(regex("^sg-[0-9a-f]+$", var.tools_security_group_id))
    error_message = "Expected a security group ID like sg-0123abcd."
  }
}

variable "admin_ssh_cidrs" {
  description = "Extra CIDRs allowed to SSH to app directly, e.g. [\"203.0.113.7/32\"]. Empty means only through tools."
  type        = list(string)
  default     = []
}
