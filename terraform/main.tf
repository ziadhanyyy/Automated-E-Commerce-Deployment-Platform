data "aws_vpc" "default" {
  default = true
}

# Latest Ubuntu Server 24.04 LTS (amd64) from Canonical
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

resource "aws_key_pair" "ansible" {
  key_name   = "depi-ansible"
  public_key = var.ansible_public_key
}

resource "aws_security_group" "app" {
  name        = "depi-app"
  description = "DEPI app server: k3s and the store"
  vpc_id      = data.aws_vpc.default.id

  tags = {
    Name = "depi-app"
  }
}

resource "aws_vpc_security_group_ingress_rule" "http" {
  security_group_id = aws_security_group.app.id
  description       = "Website"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_ingress_rule" "https" {
  security_group_id = aws_security_group.app.id
  description       = "Website (HTTPS)"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_ingress_rule" "ssh_from_tools" {
  security_group_id            = aws_security_group.app.id
  description                  = "SSH from the tools server (Ansible)"
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
  referenced_security_group_id = var.tools_security_group_id
}

resource "aws_vpc_security_group_ingress_rule" "ssh_admin" {
  for_each = toset(var.admin_ssh_cidrs)

  security_group_id = aws_security_group.app.id
  description       = "SSH from an admin address"
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = each.value
}

resource "aws_vpc_security_group_ingress_rule" "kube_api_from_tools" {
  security_group_id            = aws_security_group.app.id
  description                  = "Kubernetes API from the tools server only"
  ip_protocol                  = "tcp"
  from_port                    = 6443
  to_port                      = 6443
  referenced_security_group_id = var.tools_security_group_id
}

resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.app.id
  description       = "All outbound (updates, image pulls)"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_instance" "app" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  key_name               = aws_key_pair.ansible.key_name
  vpc_security_group_ids = [aws_security_group.app.id]

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.root_volume_size
    encrypted             = true
    delete_on_termination = true
  }

  metadata_options {
    http_tokens   = "required" # IMDSv2 only
    http_endpoint = "enabled"
  }

  tags = {
    Name = "app"
  }

  lifecycle {
    # A newer Ubuntu image must not replace the running server.
    ignore_changes = [ami]
  }
}

# The Elastic IP lives in ./eip so it survives destroying this stack.
data "aws_eip" "app" {
  filter {
    name   = "tag:Name"
    values = ["depi-app-ip"]
  }
}

resource "aws_eip_association" "app" {
  allocation_id = data.aws_eip.app.id
  instance_id   = aws_instance.app.id
}
