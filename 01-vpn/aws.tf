# ==============================================================================
# AWS SIDE
# ==============================================================================
#
# A VPC with one private subnet and no internet gateway or NAT: the only way
# in or out is the VPN, plus the SSM endpoints used to run commands on the VM.
# ==============================================================================

resource "aws_vpc" "lab" {
  cidr_block           = var.aws_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "vpn-lab-vpc" }
}

data "aws_availability_zones" "available" {
  state = "available"
}

resource "aws_subnet" "vm" {
  vpc_id            = aws_vpc.lab.id
  cidr_block        = var.aws_vm_subnet
  availability_zone = data.aws_availability_zones.available.names[0]
  tags              = { Name = "vpn-lab-subnet" }
}

resource "aws_route_table" "vm" {
  vpc_id = aws_vpc.lab.id
  tags   = { Name = "vpn-lab-rt" }
}

resource "aws_route_table_association" "vm" {
  subnet_id      = aws_subnet.vm.id
  route_table_id = aws_route_table.vm.id
}

# ------------------------------------------------------------------------------
# Security groups
# ------------------------------------------------------------------------------

resource "aws_security_group" "vm" {
  name        = "vpn-lab-vm-sg"
  description = "HTTP and ping from the Azure VNet"
  vpc_id      = aws_vpc.lab.id

  ingress {
    description = "HTTP from Azure"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [var.azure_cidr]
  }

  ingress {
    description = "Ping from Azure"
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = [var.azure_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "vpn-lab-vm-sg" }
}

resource "aws_security_group" "endpoints" {
  name        = "vpn-lab-endpoints-sg"
  description = "HTTPS from the VPC to the SSM endpoints"
  vpc_id      = aws_vpc.lab.id

  ingress {
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [var.aws_cidr]
  }

  tags = { Name = "vpn-lab-endpoints-sg" }
}

# ------------------------------------------------------------------------------
# SSM endpoints (no NAT, no internet gateway)
# ------------------------------------------------------------------------------

resource "aws_vpc_endpoint" "ssm" {
  for_each            = toset(["ssm", "ssmmessages", "ec2messages"])
  vpc_id              = aws_vpc.lab.id
  service_name        = "com.amazonaws.${var.aws_region}.${each.key}"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.vm.id]
  security_group_ids  = [aws_security_group.endpoints.id]
  private_dns_enabled = true
  tags                = { Name = "vpn-lab-${each.key}" }
}

# ------------------------------------------------------------------------------
# VM
# ------------------------------------------------------------------------------

resource "aws_iam_role" "vm" {
  name = "vpn-lab-aws-vm-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.vm.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "vm" {
  name = "vpn-lab-aws-vm-profile"
  role = aws_iam_role.vm.name
}

data "aws_ssm_parameter" "ubuntu_26_04" {
  name = "/aws/service/canonical/ubuntu/server/26.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

resource "aws_instance" "vm" {
  ami                    = data.aws_ssm_parameter.ubuntu_26_04.value
  instance_type          = var.aws_instance_type
  subnet_id              = aws_subnet.vm.id
  vpc_security_group_ids = [aws_security_group.vm.id]
  iam_instance_profile   = aws_iam_instance_profile.vm.name

  user_data = templatefile("${path.module}/scripts/web.sh.tpl", {
    cloud = "AWS"
  })

  # User data only runs on first boot, so a change needs a new instance.
  user_data_replace_on_change = true

  metadata_options {
    http_tokens = "required"
  }

  tags = { Name = "vpn-lab-aws-vm" }

  # The SSM agent registers through the endpoints, so they come first.
  depends_on = [aws_vpc_endpoint.ssm]

  lifecycle {
    ignore_changes = [ami]
  }
}

# ==============================================================================
# AWS VPN
# ==============================================================================
#
# The customer gateway is Azure's VPN gateway public IP. With static routing
# its ASN is never used, but AWS requires one.
# ==============================================================================

resource "aws_vpn_gateway" "lab" {
  vpc_id = aws_vpc.lab.id
  tags   = { Name = "vpn-lab-vgw" }
}

resource "aws_customer_gateway" "azure" {
  ip_address = azurerm_public_ip.vpn.ip_address
  bgp_asn    = 65000
  type       = "ipsec.1"
  tags       = { Name = "vpn-lab-cgw-azure" }
}

# ------------------------------------------------------------------------------
# VPN connection: two tunnels, each to Azure's one gateway IP
# ------------------------------------------------------------------------------
#
# The IKE and IPsec settings are pinned to one proposal that matches the
# IPsec policy on the Azure connections (vpn.tf), so both ends agree on the
# first try: IKEv2, AES-256, SHA-256, DH group 14, PFS on.
#
# startup_action = "start" makes AWS initiate the tunnels as well, so they
# do not sit DOWN waiting for Azure to dial in.
# ------------------------------------------------------------------------------

resource "aws_vpn_connection" "azure" {
  vpn_gateway_id      = aws_vpn_gateway.lab.id
  customer_gateway_id = aws_customer_gateway.azure.id
  type                = "ipsec.1"
  static_routes_only  = true

  tunnel1_ike_versions                 = ["ikev2"]
  tunnel1_phase1_encryption_algorithms = ["AES256"]
  tunnel1_phase1_integrity_algorithms  = ["SHA2-256"]
  tunnel1_phase1_dh_group_numbers      = [14]
  tunnel1_phase2_encryption_algorithms = ["AES256"]
  tunnel1_phase2_integrity_algorithms  = ["SHA2-256"]
  tunnel1_phase2_dh_group_numbers      = [14]
  tunnel1_startup_action               = "start"

  tunnel2_ike_versions                 = ["ikev2"]
  tunnel2_phase1_encryption_algorithms = ["AES256"]
  tunnel2_phase1_integrity_algorithms  = ["SHA2-256"]
  tunnel2_phase1_dh_group_numbers      = [14]
  tunnel2_phase2_encryption_algorithms = ["AES256"]
  tunnel2_phase2_integrity_algorithms  = ["SHA2-256"]
  tunnel2_phase2_dh_group_numbers      = [14]
  tunnel2_startup_action               = "start"

  tags = { Name = "vpn-lab-vpn-azure" }
}

# Traffic for Azure's address space goes into the VPN ...
resource "aws_vpn_connection_route" "azure" {
  vpn_connection_id      = aws_vpn_connection.azure.id
  destination_cidr_block = var.azure_cidr
}

# ... and the virtual private gateway puts that route in the subnet's table.
resource "aws_vpn_gateway_route_propagation" "vm" {
  vpn_gateway_id = aws_vpn_gateway.lab.id
  route_table_id = aws_route_table.vm.id
}
