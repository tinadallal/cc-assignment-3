output "public_ip" {
  description = "The VM's public IP address."
  value       = azurerm_public_ip.main.ip_address
}

output "ssh" {
  description = "How to log in."
  value       = "ssh ${var.admin_username}@${azurerm_public_ip.main.ip_address}"
}

output "app_url" {
  description = "Where the application answers once Ansible has configured the VM."
  value       = "http://${azurerm_public_ip.main.fqdn}/"
}

output "resource_group" {
  description = "Everything lives here; terraform destroy removes it."
  value       = azurerm_resource_group.main.name
}

output "fqdn" {
  description = "The DNS name Azure gives the public IP."
  value       = azurerm_public_ip.main.fqdn
}
