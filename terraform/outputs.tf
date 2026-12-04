output "app_public_ip" {
  description = "Fixed public IP (Elastic IP) of app. The site is https://<this with dots as dashes>.sslip.io/"
  value       = data.aws_eip.app.public_ip
}

output "app_private_ip" {
  description = "Private IP of app. Use it in the Ansible inventory and kubeconfig."
  value       = aws_instance.app.private_ip
}

output "app_security_group_id" {
  description = "Security group of app."
  value       = aws_security_group.app.id
}
