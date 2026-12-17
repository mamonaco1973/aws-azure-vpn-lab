# ==============================================================================
# AZURE VPN GATEWAY AND CONNECTIONS
# ==============================================================================
#
# VpnGw1AZ is the smallest zone-redundant SKU. Its public IP must be
# Standard and zone-redundant. The IP is created first and AWS's customer
# gateway points at it, so the AWS side is built while the gateway itself
# is still deploying (25-45 minutes).
#
# The gateway is active-standby: one public IP. Both AWS tunnels end on it,
# as two local network gateways (one per AWS tunnel outside IP) and two
# connections. Each local network gateway lists the AWS VPC's address space,
# which is all the static routing Azure needs.
# ==============================================================================

resource "azurerm_public_ip" "vpn" {
  name                = "vpn-lab-gw-ip"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = ["1", "2", "3"]
}

resource "azurerm_virtual_network_gateway" "vpn" {
  name                = "vpn-lab-gw"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name

  type          = "Vpn"
  vpn_type      = "RouteBased"
  sku           = var.azure_gateway_sku
  generation    = "Generation1"
  active_active = false
  bgp_enabled   = false

  ip_configuration {
    name                          = "gw-ip"
    public_ip_address_id          = azurerm_public_ip.vpn.id
    private_ip_address_allocation = "Dynamic"
    subnet_id                     = azurerm_subnet.gateway.id
  }

  # While a VPN gateway deploys, Azure holds every other change to its VNet:
  # a NIC or NSG association started alongside it waits the full 20+
  # minutes. Building the VM side first keeps the gateway the only long wait.
  depends_on = [
    azurerm_subnet_network_security_group_association.vm,
    azurerm_linux_virtual_machine.vm,
  ]
}

# ------------------------------------------------------------------------------
# One local network gateway and one connection per AWS tunnel
# ------------------------------------------------------------------------------

locals {
  aws_tunnels = {
    tunnel1 = {
      ip  = aws_vpn_connection.azure.tunnel1_address
      psk = aws_vpn_connection.azure.tunnel1_preshared_key
    }
    tunnel2 = {
      ip  = aws_vpn_connection.azure.tunnel2_address
      psk = aws_vpn_connection.azure.tunnel2_preshared_key
    }
  }
}

resource "azurerm_local_network_gateway" "aws" {
  for_each            = local.aws_tunnels
  name                = "vpn-lab-lng-aws-${each.key}"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  gateway_address     = each.value.ip
  address_space       = [var.aws_cidr]
}

# The IPsec policy matches the AWS tunnel options in aws.tf. The SA
# lifetime is AWS's phase 2 default (one hour).
resource "azurerm_virtual_network_gateway_connection" "aws" {
  for_each            = local.aws_tunnels
  name                = "vpn-lab-conn-aws-${each.key}"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name

  type                       = "IPsec"
  connection_protocol        = "IKEv2"
  virtual_network_gateway_id = azurerm_virtual_network_gateway.vpn.id
  local_network_gateway_id   = azurerm_local_network_gateway.aws[each.key].id
  shared_key                 = each.value.psk

  ipsec_policy {
    ike_encryption   = "AES256"
    ike_integrity    = "SHA256"
    dh_group         = "DHGroup14"
    ipsec_encryption = "AES256"
    ipsec_integrity  = "SHA256"
    pfs_group        = "PFS2048"
    sa_lifetime      = 3600
  }
}
