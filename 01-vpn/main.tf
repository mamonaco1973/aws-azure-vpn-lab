# ==============================================================================
# AWS <-> AZURE SITE-TO-SITE VPN LAB
# ==============================================================================
#
# One AWS VPC and one Azure VNet joined by an IPsec site-to-site VPN, with no
# on-premises gear in between: each cloud's managed VPN gateway is the other
# one's "customer" device.
#
#   AWS   10.0.0.0/16    VPC, virtual private gateway, customer gateway,
#                        site-to-site VPN connection (two tunnels)
#   Azure 172.16.0.0/16  VNet, VPN gateway (VpnGw1AZ), one local network
#                        gateway and one connection per AWS tunnel
#
# Routing is static: AWS has a static route to 172.16.0.0/16, Azure's local
# network gateways list 10.0.0.0/16. No BGP.
#
# Each side has one small Ubuntu 26.04 VM with no public IP and no internet
# path. It serves a page naming its cloud on port 80 (python3, already on
# the image, so nothing is installed). AWS's VM is reached with SSM through
# VPC endpoints, Azure's with Run Command.
#
# Build order, which Terraform works out from the references:
#
#   Azure public IP --> AWS customer gateway --> AWS VPN connection
#   AWS tunnel IPs and keys --> Azure local network gateways --> connections
#   Azure VPN gateway (25-45 minutes) ----------------------------^
# ==============================================================================

terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.0"
    }
    tls = {
      source = "hashicorp/tls"
    }
    random = {
      source = "hashicorp/random"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

provider "azurerm" {
  features {}
}

# ------------------------------------------------------------------------------
# Variables
# ------------------------------------------------------------------------------

variable "aws_region" {
  description = "AWS region for the VPC and VPN."
  type        = string
  default     = "us-east-1"
}

variable "azure_location" {
  description = "Azure region for the VNet and VPN gateway."
  type        = string
  default     = "centralus"
}

variable "aws_cidr" {
  description = "AWS VPC address space."
  type        = string
  default     = "10.0.0.0/16"
}

variable "aws_vm_subnet" {
  description = "AWS subnet for the VM and the SSM endpoints."
  type        = string
  default     = "10.0.1.0/24"
}

variable "azure_cidr" {
  description = "Azure VNet address space."
  type        = string
  default     = "172.16.0.0/16"
}

variable "azure_vm_subnet" {
  description = "Azure subnet for the VM."
  type        = string
  default     = "172.16.1.0/24"
}

variable "azure_gateway_subnet" {
  description = "Azure GatewaySubnet (a /27 is the recommended minimum)."
  type        = string
  default     = "172.16.255.0/27"
}

variable "azure_gateway_sku" {
  description = "Azure VPN gateway SKU. The non-AZ SKUs (VpnGw1-5) were retired in September 2026."
  type        = string
  default     = "VpnGw1AZ"
}

variable "aws_instance_type" {
  description = "AWS VM size."
  type        = string
  default     = "t3.micro"
}

variable "azure_vm_size" {
  description = "Azure VM size."
  type        = string
  default     = "Standard_B2s"
}
