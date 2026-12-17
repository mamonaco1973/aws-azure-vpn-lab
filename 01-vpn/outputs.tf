output "aws_region" {
  value = var.aws_region
}

output "aws_vm_id" {
  value = aws_instance.vm.id
}

output "aws_vm_ip" {
  value = aws_instance.vm.private_ip
}

output "aws_vpn_id" {
  value = aws_vpn_connection.azure.id
}

output "azure_resource_group" {
  value = azurerm_resource_group.lab.name
}

output "azure_vm_name" {
  value = azurerm_linux_virtual_machine.vm.name
}

output "azure_vm_ip" {
  value = azurerm_network_interface.vm.private_ip_address
}

output "azure_gateway_ip" {
  value = azurerm_public_ip.vpn.ip_address
}

output "azure_connections" {
  value = [for c in azurerm_virtual_network_gateway_connection.aws : c.name]
}

output "azure_vm_password" {
  value     = random_password.vm.result
  sensitive = true
}
